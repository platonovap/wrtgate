package main

import (
	"bufio"
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/subtle"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"errors"
	"flag"
	"fmt"
	"log"
	"math/big"
	"net"
	"net/http"
	"os"
	"os/signal"
	"strings"
	"sync"
	"syscall"
	"time"

	"github.com/gorilla/websocket"
	"github.com/hashicorp/yamux"
)

type serverConfig struct {
	Listen            string
	Path              string
	Token             string
	UseTLS            bool
	CertFile          string
	KeyFile           string
	SNI               string
	AllowPorts        map[int]bool
	KeepaliveInterval time.Duration
	KeepaliveCount    int
}

type forwardBinding struct {
	spec     forwardSpec
	listener net.Listener
}

type tunnelServer struct {
	cfg serverConfig

	mu       sync.RWMutex
	session  *yamux.Session
	wsConn   *wsNetConn
	bindings map[string]*forwardBinding // key: remoteAddr ("0.0.0.0:8088")
	targets  map[string]string          // key: remoteAddr -> localAddr ("127.0.0.1:80")
}

func newTunnelServer(cfg serverConfig) *tunnelServer {
	return &tunnelServer{
		cfg:      cfg,
		bindings: make(map[string]*forwardBinding),
		targets:  make(map[string]string),
	}
}

func (s *tunnelServer) checkToken(r *http.Request) bool {
	auth := r.Header.Get("Authorization")
	const prefix = "Bearer "
	if !strings.HasPrefix(auth, prefix) {
		return false
	}
	got := auth[len(prefix):]
	return subtle.ConstantTimeCompare([]byte(got), []byte(s.cfg.Token)) == 1
}

func (s *tunnelServer) isPortAllowed(port int) bool {
	if len(s.cfg.AllowPorts) == 0 {
		return true
	}
	return s.cfg.AllowPorts[port]
}

func (s *tunnelServer) activateSession(sess *yamux.Session, wsc *wsNetConn, specs []forwardSpec) error {
	for _, sp := range specs {
		if !s.isPortAllowed(sp.RemotePort) {
			return fmt.Errorf("remote port %d is not allowed", sp.RemotePort)
		}
	}

	s.mu.Lock()
	defer s.mu.Unlock()

	if s.session != nil {
		log.Printf("replacing existing tunnel session")
		_ = s.session.Close()
		s.session = nil
	}
	if s.wsConn != nil {
		_ = s.wsConn.Close()
		s.wsConn = nil
	}

	desired := make(map[string]forwardSpec, len(specs))
	for _, sp := range specs {
		desired[sp.RemoteAddr()] = sp
	}

	// Close listeners that are no longer requested
	for addr, b := range s.bindings {
		if _, ok := desired[addr]; !ok {
			_ = b.listener.Close()
			delete(s.bindings, addr)
			delete(s.targets, addr)
			log.Printf("closed unused forward listener %s", addr)
		}
	}

	// Open any new listeners (reuse existing ones cleanly!)
	for addr, sp := range desired {
		s.targets[addr] = sp.LocalAddr()
		if _, exists := s.bindings[addr]; exists {
			continue
		}
		ln, err := net.Listen("tcp", addr)
		if err != nil {
			for a, b := range s.bindings {
				_ = b.listener.Close()
				delete(s.bindings, a)
				delete(s.targets, a)
			}
			return fmt.Errorf("listen %s: %w", addr, err)
		}
		b := &forwardBinding{spec: sp, listener: ln}
		s.bindings[addr] = b
		log.Printf("forwarding %s -> %s", addr, sp.LocalAddr())
		go s.acceptLoop(addr, ln)
	}

	s.session = sess
	s.wsConn = wsc
	return nil
}

func (s *tunnelServer) clearSession(sess *yamux.Session) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.session == sess {
		s.session = nil
		s.wsConn = nil
		for addr, b := range s.bindings {
			_ = b.listener.Close()
			delete(s.bindings, addr)
			delete(s.targets, addr)
		}
		log.Printf("tunnel session disconnected (released forward ports)")
	}
}

func (s *tunnelServer) closeAll() {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.session != nil {
		_ = s.session.Close()
		s.session = nil
	}
	if s.wsConn != nil {
		_ = s.wsConn.Close()
		s.wsConn = nil
	}
	for addr, b := range s.bindings {
		_ = b.listener.Close()
		delete(s.bindings, addr)
		delete(s.targets, addr)
	}
}

func (s *tunnelServer) acceptLoop(remoteAddr string, ln net.Listener) {
	for {
		conn, err := ln.Accept()
		if err != nil {
			if errors.Is(err, net.ErrClosed) {
				return
			}
			time.Sleep(100 * time.Millisecond)
			continue
		}
		go s.handleForwardedConn(remoteAddr, conn)
	}
}

func (s *tunnelServer) handleForwardedConn(remoteAddr string, clientConn net.Conn) {
	s.mu.RLock()
	sess := s.session
	localTarget := s.targets[remoteAddr]
	s.mu.RUnlock()

	if sess == nil || sess.IsClosed() || localTarget == "" {
		_ = clientConn.Close()
		return
	}

	stream, err := sess.Open()
	if err != nil {
		_ = clientConn.Close()
		return
	}

	_ = stream.SetDeadline(time.Now().Add(15 * time.Second))
	if _, err := fmt.Fprintf(stream, "CONNECT %s\n", localTarget); err != nil {
		_ = stream.Close()
		_ = clientConn.Close()
		return
	}

	br := bufio.NewReader(stream)
	resp, err := readLineLimited(br)
	if err != nil || resp != "OK" {
		_ = stream.Close()
		_ = clientConn.Close()
		return
	}
	_ = stream.SetDeadline(time.Time{})

	// If bufio.Reader already buffered bytes after "OK\n", flush them first
	if br.Buffered() > 0 {
		buf := make([]byte, br.Buffered())
		if n, _ := br.Read(buf); n > 0 {
			_, _ = clientConn.Write(buf[:n])
		}
	}

	proxyBidirectional(clientConn, stream)
}

func (s *tunnelServer) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	reqPath := strings.TrimRight(r.URL.Path, "/")
	cfgPath := strings.TrimRight(s.cfg.Path, "/")
	if reqPath != cfgPath {
		log.Printf("rejected request from %s: path mismatch (got=%q, want=%q)", r.RemoteAddr, r.URL.Path, s.cfg.Path)
		http.NotFound(w, r)
		return
	}
	if !s.checkToken(r) {
		log.Printf("rejected request from %s: invalid auth token", r.RemoteAddr)
		http.NotFound(w, r)
		return
	}

	specs, err := decodeForwards(r.Header.Get(headerForwards))
	if err != nil {
		http.Error(w, "bad forwards", http.StatusBadRequest)
		return
	}
	for _, sp := range specs {
		if !s.isPortAllowed(sp.RemotePort) {
			http.Error(w, "port not allowed", http.StatusForbidden)
			return
		}
	}

	upgrader := websocket.Upgrader{
		HandshakeTimeout: 15 * time.Second,
		ReadBufferSize:   32 * 1024,
		WriteBufferSize:  32 * 1024,
		CheckOrigin:      func(*http.Request) bool { return true },
	}
	ws, err := upgrader.Upgrade(w, r, nil)
	if err != nil {
		log.Printf("websocket upgrade failed from %s: %v", r.RemoteAddr, err)
		return
	}

	kaTimeout := s.cfg.KeepaliveInterval * time.Duration(s.cfg.KeepaliveCount)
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
	ycfg.KeepAliveInterval = s.cfg.KeepaliveInterval
	ycfg.ConnectionWriteTimeout = 20 * time.Second
	ycfg.LogOutput = os.Stderr

	sess, err := yamux.Server(wsc, ycfg)
	if err != nil {
		_ = wsc.Close()
		log.Printf("yamux server init failed: %v", err)
		return
	}

	if err := s.activateSession(sess, wsc, specs); err != nil {
		_ = sess.Close()
		_ = wsc.Close()
		log.Printf("activate session failed: %v", err)
		return
	}

	log.Printf("client connected from %s (%d forwards)", r.RemoteAddr, len(specs))

	done := make(chan struct{})
	go func() {
		ticker := time.NewTicker(s.cfg.KeepaliveInterval)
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

	// Wait until session closes
	<-sess.CloseChan()
	close(done)
	s.clearSession(sess)
	_ = wsc.Close()
}

func generateSelfSignedCert(host string) (tls.Certificate, error) {
	priv, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		return tls.Certificate{}, err
	}
	serialLimit := new(big.Int).Lsh(big.NewInt(1), 128)
	serial, err := rand.Int(rand.Reader, serialLimit)
	if err != nil {
		return tls.Certificate{}, err
	}
	if host == "" {
		host = "localhost"
	}
	tmpl := x509.Certificate{
		SerialNumber: serial,
		Subject: pkix.Name{
			CommonName: host,
		},
		NotBefore:             time.Now().Add(-time.Hour),
		NotAfter:              time.Now().Add(10 * 365 * 24 * time.Hour),
		KeyUsage:              x509.KeyUsageKeyEncipherment | x509.KeyUsageDigitalSignature,
		ExtKeyUsage:           []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth},
		BasicConstraintsValid: true,
	}
	if ip := net.ParseIP(host); ip != nil {
		tmpl.IPAddresses = []net.IP{ip}
	} else {
		tmpl.DNSNames = []string{host}
	}
	der, err := x509.CreateCertificate(rand.Reader, &tmpl, &tmpl, &priv.PublicKey, priv)
	if err != nil {
		return tls.Certificate{}, err
	}
	return tls.Certificate{
		Certificate: [][]byte{der},
		PrivateKey:  priv,
	}, nil
}

func runServer(args []string) int {
	fs := flag.NewFlagSet("server", flag.ContinueOnError)
	listenAddr := fs.String("listen", ":8443", "Listen address (e.g. :8443 or 127.0.0.1:8443 behind nginx)")
	wsPath := fs.String("path", "/wrtgate", "WebSocket endpoint path")
	token := fs.String("token", "", "Shared auth token")
	secretFile := fs.String("secret-file", "", "File containing shared auth token")
	useTLS := fs.Bool("tls", true, "Enable TLS (set -tls=false behind TLS-terminating reverse proxy)")
	certFile := fs.String("cert", "", "TLS certificate PEM file (auto self-signed if empty)")
	keyFile := fs.String("key", "", "TLS private key PEM file")
	sni := fs.String("sni", "localhost", "CN/SAN for auto-generated self-signed cert")
	allowPortsStr := fs.String("allow-ports", "", "Comma-separated list of allowed remote forward ports (empty = any)")
	kaInterval := fs.Int("keepalive-interval", 15, "Keepalive interval in seconds")
	kaCount := fs.Int("keepalive-count", 5, "Missed keepalives before disconnect")

	if err := fs.Parse(args); err != nil {
		return 2
	}

	sec, err := readSecret(*token, *secretFile)
	if err != nil {
		fmt.Fprintf(os.Stderr, "Error: %v\n", err)
		return 2
	}

	allowPorts := make(map[int]bool)
	if strings.TrimSpace(*allowPortsStr) != "" {
		for _, pStr := range strings.Split(*allowPortsStr, ",") {
			p, err := parsePort(strings.TrimSpace(pStr))
			if err != nil {
				fmt.Fprintf(os.Stderr, "Error: invalid --allow-ports: %v\n", err)
				return 2
			}
			allowPorts[p] = true
		}
	}

	path := *wsPath
	if !strings.HasPrefix(path, "/") {
		path = "/" + path
	}

	cfg := serverConfig{
		Listen:            *listenAddr,
		Path:              path,
		Token:             sec,
		UseTLS:            *useTLS,
		CertFile:          *certFile,
		KeyFile:           *keyFile,
		SNI:               *sni,
		AllowPorts:        allowPorts,
		KeepaliveInterval: time.Duration(*kaInterval) * time.Second,
		KeepaliveCount:    *kaCount,
	}

	ts := newTunnelServer(cfg)
	httpSrv := &http.Server{
		Addr:              cfg.Listen,
		Handler:           ts,
		ReadHeaderTimeout: 15 * time.Second,
	}

	var ln net.Listener
	if cfg.UseTLS {
		var tlsCert tls.Certificate
		if cfg.CertFile != "" && cfg.KeyFile != "" {
			tlsCert, err = tls.LoadX509KeyPair(cfg.CertFile, cfg.KeyFile)
			if err != nil {
				fmt.Fprintf(os.Stderr, "Error loading TLS cert/key: %v\n", err)
				return 1
			}
		} else {
			tlsCert, err = generateSelfSignedCert(cfg.SNI)
			if err != nil {
				fmt.Fprintf(os.Stderr, "Error generating self-signed cert: %v\n", err)
				return 1
			}
			log.Printf("using auto-generated self-signed TLS certificate (CN=%s)", cfg.SNI)
		}
		tlsCfg := &tls.Config{
			MinVersion:   tls.VersionTLS12,
			Certificates: []tls.Certificate{tlsCert},
		}
		rawLn, err := net.Listen("tcp", cfg.Listen)
		if err != nil {
			fmt.Fprintf(os.Stderr, "Error listening on %s: %v\n", cfg.Listen, err)
			return 1
		}
		ln = tls.NewListener(rawLn, tlsCfg)
		log.Printf("wrtgate-tunnel server listening on wss://%s%s", cfg.Listen, cfg.Path)
	} else {
		ln, err = net.Listen("tcp", cfg.Listen)
		if err != nil {
			fmt.Fprintf(os.Stderr, "Error listening on %s: %v\n", cfg.Listen, err)
			return 1
		}
		log.Printf("wrtgate-tunnel server listening on ws://%s%s (plain, behind reverse proxy)", cfg.Listen, cfg.Path)
	}

	sigCh := make(chan os.Signal, 1)
	signal.Notify(sigCh, syscall.SIGINT, syscall.SIGTERM)
	go func() {
		<-sigCh
		log.Printf("shutting down...")
		ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
		defer cancel()
		_ = httpSrv.Shutdown(ctx)
		ts.closeAll()
	}()

	if err := httpSrv.Serve(ln); err != nil && !errors.Is(err, http.ErrServerClosed) {
		fmt.Fprintf(os.Stderr, "Server error: %v\n", err)
		return 1
	}
	return 0
}
