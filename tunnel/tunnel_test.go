package main

import (
	"bytes"
	"crypto/rand"
	"crypto/tls"
	"fmt"
	"io"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"testing"
	"time"
)

func startEchoServer(t *testing.T) (string, func()) {
	t.Helper()
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("echo listen: %v", err)
	}
	go func() {
		for {
			c, err := ln.Accept()
			if err != nil {
				return
			}
			go func(conn net.Conn) {
				defer conn.Close()
				_, _ = io.Copy(conn, conn)
			}(c)
		}
	}()
	return ln.Addr().String(), func() { _ = ln.Close() }
}

func freeTCPPort(t *testing.T) int {
	t.Helper()
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("freeTCPPort: %v", err)
	}
	port := ln.Addr().(*net.TCPAddr).Port
	_ = ln.Close()
	return port
}

func TestWSSReverseTunnelEndToEndAndReconnect(t *testing.T) {
	echoAddr, stopEcho := startEchoServer(t)
	defer stopEcho()

	_, echoPortStr, _ := net.SplitHostPort(echoAddr)
	fwdPort := freeTCPPort(t)

	// Start TLS tunnel server with auto self-signed cert
	cert, err := generateSelfSignedCert("127.0.0.1")
	if err != nil {
		t.Fatalf("generateSelfSignedCert: %v", err)
	}
	ts := newTunnelServer(serverConfig{
		Listen:            "127.0.0.1:0",
		Path:              "/wrtgate-test",
		Token:             "super-secret-token",
		UseTLS:            true,
		AllowPorts:        map[int]bool{fwdPort: true},
		KeepaliveInterval: 5 * time.Second,
		KeepaliveCount:    3,
	})
	rawLn, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("server listen: %v", err)
	}
	tlsLn := tls.NewListener(rawLn, &tls.Config{
		MinVersion:   tls.VersionTLS12,
		Certificates: []tls.Certificate{cert},
	})
	httpSrv := &http.Server{Handler: ts}
	go func() { _ = httpSrv.Serve(tlsLn) }()
	defer func() {
		_ = httpSrv.Close()
		ts.closeAll()
	}()

	wsURL := fmt.Sprintf("wss://%s/wrtgate-test", rawLn.Addr().String())
	tmpDir := t.TempDir()
	markerPath := filepath.Join(tmpDir, "connected")
	secretPath := filepath.Join(tmpDir, "secret")
	if err := os.WriteFile(secretPath, []byte("super-secret-token\n"), 0600); err != nil {
		t.Fatalf("write secret: %v", err)
	}

	// Test wrong token -> returns exit code 5 (E_AUTH)
	badCode := runClient([]string{
		"--url", wsURL,
		"--token", "wrong-token",
		"--insecure",
		"--forward", fmt.Sprintf("127.0.0.1:%d:127.0.0.1:%s", fwdPort, echoPortStr),
	})
	if badCode != 5 {
		t.Fatalf("expected exit code 5 for wrong token, got %d", badCode)
	}

	// Start valid client #1 in background
	clientDone := make(chan int, 1)
	go func() {
		rc := runClient([]string{
			"--url", wsURL,
			"--secret-file", secretPath,
			"--insecure",
			"--sni", "127.0.0.1",
			"--connected-marker", markerPath,
			"--keepalive-interval", "5",
			"--keepalive-count", "3",
			"--forward", fmt.Sprintf("127.0.0.1:%d:127.0.0.1:%s", fwdPort, echoPortStr),
		})
		clientDone <- rc
	}()

	// Wait for connected marker
	deadline := time.Now().Add(5 * time.Second)
	for time.Now().Before(deadline) {
		if _, err := os.Stat(markerPath); err == nil {
			break
		}
		time.Sleep(50 * time.Millisecond)
	}
	if _, err := os.Stat(markerPath); err != nil {
		t.Fatalf("connected marker was not created")
	}

	// Send 128 KB payload (>16 KB DPI threshold) through the forwarded port
	payload := make([]byte, 128*1024)
	if _, err := rand.Read(payload); err != nil {
		t.Fatalf("rand.Read: %v", err)
	}
	verifyTransfer := func() {
		conn, err := net.DialTimeout("tcp", fmt.Sprintf("127.0.0.1:%d", fwdPort), 3*time.Second)
		if err != nil {
			t.Fatalf("dial forwarded port: %v", err)
		}
		defer conn.Close()
		_ = conn.SetDeadline(time.Now().Add(10 * time.Second))

		errCh := make(chan error, 1)
		go func() {
			_, werr := conn.Write(payload)
			if cw, ok := conn.(interface{ CloseWrite() error }); ok {
				_ = cw.CloseWrite()
			}
			errCh <- werr
		}()
		got, err := io.ReadAll(conn)
		if err != nil {
			t.Fatalf("read echoed payload: %v", err)
		}
		if werr := <-errCh; werr != nil {
			t.Fatalf("write payload: %v", werr)
		}
		if !bytes.Equal(got, payload) {
			t.Fatalf("payload mismatch: got %d bytes, want %d bytes", len(got), len(payload))
		}
	}

	verifyTransfer()

	// Reconnect: start client #2 while client #1 is still connected.
	// Server must cleanly replace session #1 without losing the forwarded port.
	marker2 := filepath.Join(tmpDir, "connected2")
	client2Done := make(chan int, 1)
	go func() {
		rc := runClient([]string{
			"--url", wsURL,
			"--secret-file", secretPath,
			"--insecure",
			"--connected-marker", marker2,
			"--forward", fmt.Sprintf("127.0.0.1:%d:127.0.0.1:%s", fwdPort, echoPortStr),
		})
		client2Done <- rc
	}()

	deadline = time.Now().Add(5 * time.Second)
	for time.Now().Before(deadline) {
		if _, err := os.Stat(marker2); err == nil {
			break
		}
		time.Sleep(50 * time.Millisecond)
	}
	if _, err := os.Stat(marker2); err != nil {
		t.Fatalf("client #2 connected marker was not created")
	}

	// Client #1 should exit cleanly after being replaced
	select {
	case <-clientDone:
	case <-time.After(5 * time.Second):
		t.Fatalf("client #1 did not exit after replacement")
	}

	// Verify data transfer works over client #2 on the same forwarded port
	verifyTransfer()

	// Shut down server and confirm client #2 exits and forwarded port is released
	_ = httpSrv.Close()
	ts.closeAll()
	select {
	case <-client2Done:
	case <-time.After(5 * time.Second):
		t.Fatalf("client #2 did not exit after server shutdown")
	}
	lnCheck, err := net.Listen("tcp", fmt.Sprintf("127.0.0.1:%d", fwdPort))
	if err != nil {
		t.Fatalf("expected forwarded port %d to be released, got: %v", fwdPort, err)
	}
	_ = lnCheck.Close()
}
