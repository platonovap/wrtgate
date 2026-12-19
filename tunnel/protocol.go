package main

import (
	"bufio"
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"net"
	"os"
	"strconv"
	"strings"
	"sync"
	"time"
)

const (
	headerForwards = "X-WrtGate-Forwards"
	maxLineLen     = 512
)

type forwardSpec struct {
	RemoteBind string
	RemotePort int
	LocalHost  string
	LocalPort  int
}

func (f forwardSpec) RemoteAddr() string {
	return net.JoinHostPort(f.RemoteBind, strconv.Itoa(f.RemotePort))
}

func (f forwardSpec) LocalAddr() string {
	return net.JoinHostPort(f.LocalHost, strconv.Itoa(f.LocalPort))
}

func (f forwardSpec) WireString() string {
	return fmt.Sprintf("%s:%d=%s:%d", f.RemoteBind, f.RemotePort, f.LocalHost, f.LocalPort)
}

// parseForward parses "remote_bind:remote_port:local_host:local_port"
// or "remote_bind:remote_port=local_host:local_port".
func parseForward(s string) (forwardSpec, error) {
	s = strings.TrimSpace(s)
	var left, right string
	if idx := strings.IndexByte(s, '='); idx != -1 {
		left = s[:idx]
		right = s[idx+1:]
	} else {
		parts := strings.Split(s, ":")
		if len(parts) != 4 {
			return forwardSpec{}, fmt.Errorf("invalid forward spec %q (expected remote_bind:remote_port:local_host:local_port)", s)
		}
		left = parts[0] + ":" + parts[1]
		right = parts[2] + ":" + parts[3]
	}

	rHost, rPortStr, err := net.SplitHostPort(left)
	if err != nil {
		return forwardSpec{}, fmt.Errorf("invalid remote addr in %q: %w", s, err)
	}
	lHost, lPortStr, err := net.SplitHostPort(right)
	if err != nil {
		return forwardSpec{}, fmt.Errorf("invalid local addr in %q: %w", s, err)
	}
	if rHost == "*" || rHost == "" {
		rHost = "0.0.0.0"
	}
	rPort, err := parsePort(rPortStr)
	if err != nil {
		return forwardSpec{}, fmt.Errorf("invalid remote port in %q: %w", s, err)
	}
	lPort, err := parsePort(lPortStr)
	if err != nil {
		return forwardSpec{}, fmt.Errorf("invalid local port in %q: %w", s, err)
	}
	return forwardSpec{
		RemoteBind: rHost,
		RemotePort: rPort,
		LocalHost:  lHost,
		LocalPort:  lPort,
	}, nil
}

func parsePort(s string) (int, error) {
	p, err := strconv.Atoi(s)
	if err != nil || p < 1 || p > 65535 {
		return 0, fmt.Errorf("port out of range: %q", s)
	}
	return p, nil
}

func encodeForwards(list []forwardSpec) string {
	parts := make([]string, 0, len(list))
	for _, f := range list {
		parts = append(parts, f.WireString())
	}
	return strings.Join(parts, ",")
}

func decodeForwards(hdr string) ([]forwardSpec, error) {
	hdr = strings.TrimSpace(hdr)
	if hdr == "" {
		return nil, errors.New("empty forwards header")
	}
	items := strings.Split(hdr, ",")
	out := make([]forwardSpec, 0, len(items))
	for _, it := range items {
		f, err := parseForward(it)
		if err != nil {
			return nil, err
		}
		out = append(out, f)
	}
	return out, nil
}

func readSecret(token, secretFile string) (string, error) {
	if token != "" {
		return token, nil
	}
	if secretFile == "" {
		return "", errors.New("token or --secret-file is required")
	}
	b, err := os.ReadFile(secretFile)
	if err != nil {
		return "", err
	}
	t := strings.TrimRight(string(b), "\r\n")
	if t == "" {
		return "", errors.New("secret file is empty")
	}
	return t, nil
}

func readLineLimited(r *bufio.Reader) (string, error) {
	line, err := r.ReadString('\n')
	if err != nil {
		return "", err
	}
	if len(line) > maxLineLen {
		return "", errors.New("control line too long")
	}
	return strings.TrimRight(line, "\r\n"), nil
}

func proxyBidirectional(a, b net.Conn) {
	var wg sync.WaitGroup
	wg.Add(2)
	cp := func(dst, src net.Conn) {
		defer wg.Done()
		_, _ = io.Copy(dst, src)
		if cw, ok := dst.(interface{ CloseWrite() error }); ok {
			_ = cw.CloseWrite()
		} else {
			_ = dst.Close()
		}
	}
	go cp(a, b)
	go cp(b, a)
	wg.Wait()
	_ = a.Close()
	_ = b.Close()
}

// dialSOCKS5 connects to targetAddr ("host:port") through a SOCKS5 proxy without auth.
func dialSOCKS5(proxyAddr, targetAddr string, timeout time.Duration) (net.Conn, error) {
	host, portStr, err := net.SplitHostPort(targetAddr)
	if err != nil {
		return nil, err
	}
	portNum, err := parsePort(portStr)
	if err != nil {
		return nil, err
	}

	conn, err := net.DialTimeout("tcp", proxyAddr, timeout)
	if err != nil {
		return nil, fmt.Errorf("socks5 dial %s: %w", proxyAddr, err)
	}
	_ = conn.SetDeadline(time.Now().Add(timeout))

	// Greeting: VER=5, NMETHODS=1, NO AUTH=0
	if _, err := conn.Write([]byte{0x05, 0x01, 0x00}); err != nil {
		_ = conn.Close()
		return nil, err
	}
	resp := make([]byte, 2)
	if _, err := io.ReadFull(conn, resp); err != nil {
		_ = conn.Close()
		return nil, err
	}
	if resp[0] != 0x05 || resp[1] != 0x00 {
		_ = conn.Close()
		return nil, fmt.Errorf("socks5 auth rejected: %v", resp)
	}

	// Request: VER=5, CMD=CONNECT(1), RSV=0, ATYP, DST.ADDR, DST.PORT
	req := []byte{0x05, 0x01, 0x00}
	if ip := net.ParseIP(host); ip != nil {
		if ip4 := ip.To4(); ip4 != nil {
			req = append(req, 0x01)
			req = append(req, ip4...)
		} else {
			req = append(req, 0x04)
			req = append(req, ip.To16()...)
		}
	} else {
		if len(host) > 255 {
			_ = conn.Close()
			return nil, errors.New("socks5 hostname too long")
		}
		req = append(req, 0x03, byte(len(host)))
		req = append(req, []byte(host)...)
	}
	var pb [2]byte
	binary.BigEndian.PutUint16(pb[:], uint16(portNum))
	req = append(req, pb[:]...)

	if _, err := conn.Write(req); err != nil {
		_ = conn.Close()
		return nil, err
	}

	hdr := make([]byte, 4)
	if _, err := io.ReadFull(conn, hdr); err != nil {
		_ = conn.Close()
		return nil, err
	}
	if hdr[0] != 0x05 || hdr[1] != 0x00 {
		_ = conn.Close()
		return nil, fmt.Errorf("socks5 connect failed (rep=%d)", hdr[1])
	}
	var discardLen int
	switch hdr[3] {
	case 0x01:
		discardLen = 4 + 2
	case 0x04:
		discardLen = 16 + 2
	case 0x03:
		lb := make([]byte, 1)
		if _, err := io.ReadFull(conn, lb); err != nil {
			_ = conn.Close()
			return nil, err
		}
		discardLen = int(lb[0]) + 2
	default:
		_ = conn.Close()
		return nil, fmt.Errorf("socks5 unknown atyp %d", hdr[3])
	}
	if _, err := io.CopyN(io.Discard, conn, int64(discardLen)); err != nil {
		_ = conn.Close()
		return nil, err
	}

	_ = conn.SetDeadline(time.Time{})
	return conn, nil
}
