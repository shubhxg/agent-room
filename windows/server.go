package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"strings"
	"sync"
	"time"
)

const (
	port    = 4777
	roomURL = "http://127.0.0.1:4777/"
)

// Server is the local HTTP + Server-Sent Events server. Same protocol as server.js and the Mac app.
type Server struct {
	page      []byte
	appStatus func() any
	onChange  func(working int)

	mu          sync.Mutex
	streams     map[chan []byte]bool
	last        map[string]Event // session -> last event, so a page reload restores the scene
	seenHook    float64
	seenBrowser float64
}

func newServer(page []byte) *Server {
	return &Server{page: page, streams: map[chan []byte]bool{}, last: map[string]Event{}}
}

// run listens on 127.0.0.1 only, and keeps retrying if another copy holds the port.
func (s *Server) run() {
	for {
		l, err := net.Listen("tcp", fmt.Sprintf("127.0.0.1:%d", port))
		if err == nil {
			log.Printf("Listening on %s", roomURL)
			err = (&http.Server{Handler: s, ReadHeaderTimeout: 10 * time.Second}).Serve(l)
		}
		log.Printf("Server stopped (%v). Retrying in 5 seconds.", err)
		time.Sleep(5 * time.Second)
	}
}

func (s *Server) publish(ev Event) {
	s.mu.Lock()
	prev, known := s.last[ev.Sid]
	switch {
	case ev.Kind == "end":
		delete(s.last, ev.Sid)
	case ev.Kind == "presence" && known:
		prev.Ts = ev.Ts // keep the state, refresh the age
		s.last[ev.Sid] = prev
	default:
		s.last[ev.Sid] = ev
	}
	data, _ := json.Marshal(ev)
	line := []byte("data: " + string(data) + "\n\n")
	for ch := range s.streams {
		select {
		case ch <- line:
		default: // a stuck page: drop it, the browser reconnects and gets a fresh snapshot
			delete(s.streams, ch)
			close(ch)
		}
	}
	working := 0
	for _, e := range s.last {
		switch e.Kind {
		case "prompt", "tool", "toolDone", "busy", "notify", "compact", "subStop":
			working++
		}
	}
	s.mu.Unlock()
	if ev.Kind != "presence" {
		log.Println(strings.TrimSpace(strings.Join([]string{ev.Source, ev.Kind, ev.Tool, ev.Detail}, " ")))
	}
	if s.onChange != nil {
		s.onChange(working)
	}
}

func (s *Server) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	// Only answer to our own address, so a website can't reach the room by pointing its name here.
	if host, _, _ := strings.Cut(r.Host, ":"); host != "127.0.0.1" && host != "localhost" {
		w.WriteHeader(http.StatusForbidden)
		return
	}
	w.Header().Set("Cache-Control", "no-store")
	switch r.Method + " " + r.URL.Path {
	case "GET /", "GET /index.html":
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		w.Write(s.page)
	case "GET /events":
		s.stream(w, r)
	case "POST /hook", "POST /browser":
		s.receive(w, r)
	case "GET /status":
		s.mu.Lock()
		out := map[string]any{"ok": true, "now": nowMs(), "lastHook": s.seenHook, "lastBrowser": s.seenBrowser, "apps": nil}
		s.mu.Unlock()
		if s.appStatus != nil {
			out["apps"] = s.appStatus()
		}
		w.Header().Set("Content-Type", "application/json")
		json.NewEncoder(w).Encode(out)
	case "GET /health":
		w.Header().Set("Content-Type", "text/plain")
		io.WriteString(w, "ok")
	default:
		w.WriteHeader(http.StatusNotFound)
	}
}

func (s *Server) receive(w http.ResponseWriter, r *http.Request) {
	// Requiring JSON stops web pages from posting fake events: browsers must send a CORS
	// preflight first for that content type, and this server never approves one.
	if !strings.Contains(r.Header.Get("Content-Type"), "application/json") {
		w.WriteHeader(http.StatusUnsupportedMediaType)
		return
	}
	body, err := io.ReadAll(http.MaxBytesReader(w, r.Body, 2_000_000))
	body = bytes.TrimPrefix(body, []byte("\xef\xbb\xbf")) // some Windows shells add a byte order mark
	var p map[string]any
	if err == nil && json.Unmarshal(body, &p) == nil {
		hook := r.URL.Path == "/hook"
		ev := (*Event)(nil)
		if hook {
			ev = fromClaudeCode(p)
		} else {
			ev = fromBrowser(p)
		}
		if ev != nil {
			s.mu.Lock()
			if hook {
				s.seenHook = nowMs()
			} else {
				s.seenBrowser = nowMs()
			}
			s.mu.Unlock()
			if ev.Kind != "hello" {
				s.publish(*ev)
			}
		}
	}
	w.WriteHeader(http.StatusNoContent)
}

func (s *Server) stream(w http.ResponseWriter, r *http.Request) {
	flusher, ok := w.(http.Flusher)
	if !ok {
		w.WriteHeader(http.StatusInternalServerError)
		return
	}
	ch := make(chan []byte, 256)
	s.mu.Lock()
	cutoff, snapshot := nowMs()-2*3600e3, []Event{}
	for sid, ev := range s.last {
		if ev.Ts < cutoff {
			delete(s.last, sid)
		} else {
			snapshot = append(snapshot, ev)
		}
	}
	s.streams[ch] = true
	s.mu.Unlock()
	defer func() { s.mu.Lock(); delete(s.streams, ch); s.mu.Unlock() }()

	data, _ := json.Marshal(snapshot)
	w.Header().Set("Content-Type", "text/event-stream")
	fmt.Fprintf(w, "event: snapshot\ndata: %s\n\n", data)
	flusher.Flush()
	ping := time.NewTicker(15 * time.Second)
	defer ping.Stop()
	for {
		msg := []byte(": ping\n\n")
		select {
		case <-r.Context().Done():
			return
		case m, open := <-ch:
			if !open {
				return
			}
			msg = m
		case <-ping.C:
		}
		if _, err := w.Write(msg); err != nil {
			return
		}
		flusher.Flush()
	}
}
