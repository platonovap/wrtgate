package main

import (
	"bufio"
	"context"
	"crypto/tls"
	"flag"
	"fmt"
	"net"
	"net/http"
	"net/url"
	"os"
	"os/signal"
	"strings"
	"syscall"
	"time"

	"github.com/gorilla/websocket"
	"github.com/hashicorp/yamux"
)

type multiFlag []string

func (m *multiFlag) String() string     { return strings.Join(*m, ",") }
func (m *multiFlag) Set(v string) error { *m = append(*m, v); return nil }

func runClient(args []string) int {
	fs := flag.NewFlagSet("client", flag.ContinueOnError)
	wsURL := fs.String("url", "", "WebSocket server URL (e.g. wss://host:8443/wrtgate)")
	token := fs.String("token", "", "Shared auth token")
	secretFile := fs.String("secret-file", "", "File containing shared auth token")
	sni := fs.String("sni", "", "Optional TLS SNI override")
	insecure := fs.Bool("insecure", false, "Skip TLS certificate verification (for self-signed certs)")
	socks5 := fs.String("socks5", "", "Optional local SOCKS5 proxy address (host:port)")
	connectTimeout := fs.Int("connect-timeout", 30, "Connection timeout in seconds")
	kaInterval := fs.Int("keepalive-interval", 15, "Keepalive interval in seconds")
	kaCount := fs.Int("keepalive-count", 5, "Missed keepalives before disconnect")
	connectedMarker := fs.String("connected-marker", "", "Path to touch once tunnel is established")
	var forwards multiFlag
	fs.Var(&forwards, "forward", "Forward rule: remote_bind:remote_port:local_host:local_port (repeatable)")

	if err := fs.Parse(args); err != nil {
		return 2
	}
	if strings.TrimSpace(*wsURL) == "" {
		fmt.Fprintln(os.Stderr, "Error: --url is required")
		return 2
	}
	parsedURL, err := url.Parse(*wsURL)
	if err != nil || (parsedURL.Scheme != "wss" && parsedURL.Scheme != "ws") {
		fmt.Fprintf(os.Stderr, "Error: invalid --url %q (must start with wss:// or ws://)\n", *wsURL)
		return 2
	}

	sec, err := readSecret(*token, *secretFile)
	if err != nil {
		fmt.Fprintf(os.Stderr, "Error: %v\n", err)
		return 2
	}

	if len(forwards) == 0 {
		fmt.Fprintln(os.Stderr, "Error: at least one --forward is required")
		return 2
	}

	specs := make([]forwardSpec, 0, len(forwards))
	allowedLocal := make(map[string]bool, len(forwards))
	for _, f := range forwards {
		sp, err := parseForward(f)
		if err != nil {
			fmt.Fprintf(os.Stderr, "Error: %v\n", err)
			return 2
		}
		specs = append(specs, sp)
		allowedLocal[sp.LocalAddr()] = true
	}

	timeout := time.Duration(*connectTimeout) * time.Second
	if timeout < 5*time.Second {
		timeout = 5 * time.Second
	}
	kaInt := time.Duration(*kaInterval) * time.Second
	if kaInt < 5*time.Second {
		kaInt = 5 * time.Second
	}
	kaCnt := *kaCount
	if kaCnt < 1 {
		kaCnt = 3
	}

	tlsCfg := &tls.Config{
		MinVersion:         tls.VersionTLS12,
		InsecureSkipVerify: *insecure, //nolint:gosec
	}
	if *sni != "" {
		tlsCfg.ServerName = *sni
	}

	dialer := websocket.Dialer{
		HandshakeTimeout: timeout,
		TLSClientConfig:  tlsCfg,
		ReadBufferSize:   32 * 1024,
		WriteBufferSize:  32 * 1024,
	}

	if strings.TrimSpace(*socks5) != "" {
		proxyAddr := strings.TrimSpace(*socks5)
		dialer.NetDialContext = func(ctx context.Context, network, addr string) (net.Conn, error) {
			return dialSOCKS5(proxyAddr, addr, timeout)
		}
	} else {
		baseDialer := &net.Dialer{
			Timeout:   timeout,
			KeepAlive: -1, // disable kernel TCP keepalive on mobile links
		}
		dialer.NetDialContext = baseDialer.DialContext
	}

	hdr := http.Header{}
	hdr.Set("Authorization", "Bearer "+sec)
	hdr.Set(headerForwards, encodeForwards(specs))
	hdr.Set("User-Agent", "Mozilla/5.0 (compatible; WrtGate/"+Version+")")

	ws, resp, err := dialer.Dial(*wsURL, hdr)
	if err != nil {
		if resp != nil {
			switch resp.StatusCode {
			case http.StatusUnauthorized, http.StatusForbidden, http.StatusNotFound:
				fmt.Fprintf(os.Stderr, "Authentication failed (HTTP %d)\n", resp.StatusCode)
				return 5
			default:
				fmt.Fprintf(os.Stderr, "Connection closed: HTTP %d: %v\n", resp.StatusCode, err)
				return 1
			}
		}
		fmt.Fprintf(os.Stderr, "Connection failed: %v\n", err)
		return 1
	}

	kaTimeout := kaInt * time.Duration(kaCnt)
	if kaTimeout < 30*time.Second {
		kaTimeout = 30 * time.Second
	}
	_ = ws.SetReadDeadline(time.Now().Add(kaTimeout))
	ws.SetPongHandler(func(string) error {
		return ws.SetReadDeadline(time.Now().Add(kaTimeout))
	})
	ws.SetPingHandler(func(appData string) error {
		_ = ws.SetReadDeadline(time.Now().Add(kaTimeout))
		return ws.WriteControl(websocket.PongMessage, []byte(appData), time.Now().Add(5*time.Second))
	})

	wsc := newWSNetConn(ws)
	ycfg := yamux.DefaultConfig()
	ycfg.EnableKeepAlive = true
	ycfg.KeepAliveInterval = kaInt
	ycfg.ConnectionWriteTimeout = 20 * time.Second
	ycfg.LogOutput = os.Stderr

	sess, err := yamux.Client(wsc, ycfg)
	if err != nil {
		_ = wsc.Close()
		fmt.Fprintf(os.Stderr, "yamux client init failed: %v\n", err)
		return 1
	}

	if *connectedMarker != "" {
		_ = os.WriteFile(*connectedMarker, []byte("ok\n"), 0600)
	}

	sigCh := make(chan os.Signal, 1)
	signal.Notify(sigCh, syscall.SIGINT, syscall.SIGTERM)
	go func() {
		<-sigCh
		_ = sess.Close()
		_ = wsc.Close()
	}()

	done := make(chan struct{})
	go func() {
		ticker := time.NewTicker(kaInt)
		defer ticker.Stop()
		for {
			select {
			case <-done:
				return
			case <-ticker.C:
				if err := wsc.WritePing(); err != nil {
					_ = sess.Close()
					return
				}
			}
		}
	}()

	for {
		stream, err := sess.Accept()
		if err != nil {
			close(done)
			_ = wsc.Close()
			fmt.Fprintf(os.Stderr, "Connection closed: %v\n", err)
			return 1
		}
		go handleClientStream(stream, allowedLocal)
	}
}

func handleClientStream(stream net.Conn, allowedLocal map[string]bool) {
	_ = stream.SetDeadline(time.Now().Add(15 * time.Second))
	br := bufio.NewReader(stream)
	line, err := readLineLimited(br)
	if err != nil {
		_ = stream.Close()
		return
	}
	if !strings.HasPrefix(line, "CONNECT ") {
		_, _ = fmt.Fprintln(stream, "ERR bad command")
		_ = stream.Close()
		return
	}
	target := strings.TrimSpace(strings.TrimPrefix(line, "CONNECT "))
	if !allowedLocal[target] {
		_, _ = fmt.Fprintln(stream, "ERR target not allowed")
		_ = stream.Close()
		return
	}

	localConn, err := net.DialTimeout("tcp", target, 10*time.Second)
	if err != nil {
		_, _ = fmt.Fprintf(stream, "ERR %v\n", err)
		_ = stream.Close()
		return
	}

	if _, err := fmt.Fprintln(stream, "OK"); err != nil {
		_ = localConn.Close()
		_ = stream.Close()
		return
	}
	_ = stream.SetDeadline(time.Time{})

	if br.Buffered() > 0 {
		buf := make([]byte, br.Buffered())
		if n, _ := br.Read(buf); n > 0 {
			_, _ = localConn.Write(buf[:n])
		}
	}

	proxyBidirectional(localConn, stream)
}
