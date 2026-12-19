package main

import (
	"fmt"
	"os"
)

// Version is injected at build time via -ldflags "-X main.Version=X.Y.Z".
var Version = "dev"

func usage() {
	fmt.Fprintf(os.Stderr, `wrtgate-tunnel %s - WebSocket/TLS reverse tunnel for WrtGate

Usage:
  wrtgate-tunnel server [flags]
  wrtgate-tunnel client [flags]
  wrtgate-tunnel version
`, Version)
}

func main() {
	if len(os.Args) < 2 {
		usage()
		os.Exit(2)
	}
	switch os.Args[1] {
	case "server":
		os.Exit(runServer(os.Args[2:]))
	case "client":
		os.Exit(runClient(os.Args[2:]))
	case "version", "-v", "--version":
		fmt.Println(Version)
		os.Exit(0)
	case "-h", "--help", "help":
		usage()
		os.Exit(0)
	default:
		fmt.Fprintf(os.Stderr, "Unknown command: %s\n", os.Args[1])
		usage()
		os.Exit(2)
	}
}
