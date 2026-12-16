// galleryd serves the community wrap gallery: a tiny JSON + PNG store on
// localhost behind nginx's /api/ proxy.
//
// Endpoints:
//   GET  /api/health
//   GET  /api/designs            -> {"designs":[...]} newest first
//   POST /api/designs            -> publish (JSON body, base64 PNG)
//   GET  /api/designs/{id}       -> one design's metadata
//   GET  /api/designs/{id}.png   -> the artwork
//
// Designs live as <id>.json + <id>.png under -data. Uploads are validated and
// rate limited per client IP. No accounts, no database.
package main

import (
	"crypto/rand"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"log"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strings"
	"sync"
	"time"
	"unicode/utf8"
)

type Design struct {
	ID        string   `json:"id"`
	Title     string   `json:"title"`
	Author    string   `json:"author"`
	VehicleID string   `json:"vehicleId"`
	Tags      []string `json:"tags"`
	Prompt    string   `json:"prompt"`
	Width     int      `json:"width"`
	Height    int      `json:"height"`
	CreatedAt string   `json:"createdAt"`
}

type store struct {
	dir      string
	mu       sync.RWMutex
	designs  map[string]Design
	rateMu   sync.Mutex
	attempts map[string][]time.Time
}

var (
	slugRe   = regexp.MustCompile(`^[a-z0-9][a-z0-9-]{0,23}$`)
	vehicleRe = regexp.MustCompile(`^[a-z0-9][a-z0-9-]{0,31}$`)
	pngMagic = []byte{0x89, 'P', 'N', 'G', 0x0d, 0x0a, 0x1a, 0x0a}
)

const (
	maxUploadBytes = 3 << 20 // decoded PNG cap
	maxBodyBytes   = 6 << 20 // JSON body cap
	maxPerHour     = 10
)

func newStore(dir string) (*store, error) {
	for _, sub := range []string{"designs", "images"} {
		if err := os.MkdirAll(filepath.Join(dir, sub), 0o755); err != nil {
			return nil, err
		}
	}
	s := &store{
		dir:      dir,
		designs:  map[string]Design{},
		attempts: map[string][]time.Time{},
	}
	entries, err := os.ReadDir(filepath.Join(dir, "designs"))
	if err != nil {
		return nil, err
	}
	for _, entry := range entries {
		if entry.IsDir() || !strings.HasSuffix(entry.Name(), ".json") {
			continue
		}
		raw, err := os.ReadFile(filepath.Join(dir, "designs", entry.Name()))
		if err != nil {
			continue
		}
		var d Design
		if json.Unmarshal(raw, &d) == nil && d.ID != "" {
			s.designs[d.ID] = d
		}
	}
	return s, nil
}

func (s *store) list() []Design {
	s.mu.RLock()
	defer s.mu.RUnlock()
	out := make([]Design, 0, len(s.designs))
	for _, d := range s.designs {
		out = append(out, d)
	}
	sort.Slice(out, func(i, j int) bool {
		if out[i].CreatedAt == out[j].CreatedAt {
			return out[i].ID > out[j].ID
		}
		return out[i].CreatedAt > out[j].CreatedAt
	})
	return out
}

func (s *store) get(id string) (Design, bool) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	d, ok := s.designs[id]
	return d, ok
}

func (s *store) allow(ip string) bool {
	s.rateMu.Lock()
	defer s.rateMu.Unlock()
	now := time.Now()
	cutoff := now.Add(-time.Hour)
	list := s.attempts[ip]
	kept := list[:0]
	for _, t := range list {
		if t.After(cutoff) {
			kept = append(kept, t)
		}
	}
	if len(kept) >= maxPerHour {
		s.attempts[ip] = kept
		return false
	}
	s.attempts[ip] = append(kept, now)
	return true
}

func newID() (string, error) {
	buf := make([]byte, 8)
	if _, err := rand.Read(buf); err != nil {
		return "", err
	}
	return hex.EncodeToString(buf), nil
}

func writeJSON(w http.ResponseWriter, status int, payload any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.Header().Set("X-Content-Type-Options", "nosniff")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(payload)
}

func writeError(w http.ResponseWriter, status int, message string) {
	writeJSON(w, status, map[string]string{"error": message})
}

type publishRequest struct {
	Title     string   `json:"title"`
	Author    string   `json:"author"`
	VehicleID string   `json:"vehicleId"`
	Tags      []string `json:"tags"`
	Prompt    string   `json:"prompt"`
	Width     int      `json:"width"`
	Height    int      `json:"height"`
	Image     string   `json:"image"`
}

func cleanText(value string, maxRunes int) string {
	value = strings.Map(func(r rune) rune {
		if r == '\n' || r == '\t' {
			return ' '
		}
		if r < 0x20 || r == 0x7f {
			return -1
		}
		return r
	}, value)
	value = strings.TrimSpace(value)
	if utf8.RuneCountInString(value) > maxRunes {
		runes := []rune(value)
		value = string(runes[:maxRunes])
	}
	return value
}

func clientIP(r *http.Request) string {
	if forwarded := r.Header.Get("X-Forwarded-For"); forwarded != "" {
		parts := strings.Split(forwarded, ",")
		if ip := strings.TrimSpace(parts[0]); ip != "" {
			return ip
		}
	}
	host, _, err := net.SplitHostPort(r.RemoteAddr)
	if err != nil {
		return r.RemoteAddr
	}
	return host
}

func (s *store) handleList(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		writeError(w, http.StatusMethodNotAllowed, "method not allowed")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"designs": s.list()})
}

func (s *store) handlePublish(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		writeError(w, http.StatusMethodNotAllowed, "method not allowed")
		return
	}
	if !s.allow(clientIP(r)) {
		writeError(w, http.StatusTooManyRequests, "Too many uploads from this address. Try again later.")
		return
	}

	r.Body = http.MaxBytesReader(w, r.Body, maxBodyBytes)
	var req publishRequest
	decoder := json.NewDecoder(r.Body)
	if err := decoder.Decode(&req); err != nil {
		var tooBig *http.MaxBytesError
		if errors.As(err, &tooBig) {
			writeError(w, http.StatusRequestEntityTooLarge, "The picture is too large.")
			return
		}
		writeError(w, http.StatusBadRequest, "Invalid request body.")
		return
	}

	title := cleanText(req.Title, 48)
	if utf8.RuneCountInString(title) < 2 {
		writeError(w, http.StatusBadRequest, "Give the wrap a title (2+ characters).")
		return
	}
	author := cleanText(req.Author, 24)
	if author == "" {
		author = "Guest"
	}
	if !vehicleRe.MatchString(req.VehicleID) {
		writeError(w, http.StatusBadRequest, "Unknown vehicle.")
		return
	}
	seen := map[string]bool{}
	tags := make([]string, 0, 6)
	for _, raw := range req.Tags {
		tag := strings.ToLower(strings.TrimSpace(raw))
		if !slugRe.MatchString(tag) {
			continue
		}
		if seen[tag] {
			continue
		}
		seen[tag] = true
		tags = append(tags, tag)
		if len(tags) == 6 {
			break
		}
	}
	if len(tags) == 0 {
		writeError(w, http.StatusBadRequest, "Pick at least one tag.")
		return
	}
	prompt := cleanText(req.Prompt, 500)

	if req.Image == "" {
		writeError(w, http.StatusBadRequest, "Missing image.")
		return
	}
	// Tolerate an accidental data URL prefix.
	encoded := req.Image
	if idx := strings.Index(encoded, ","); strings.HasPrefix(encoded, "data:") && idx > 0 {
		encoded = encoded[idx+1:]
	}
	image, err := base64.StdEncoding.DecodeString(encoded)
	if err != nil {
		writeError(w, http.StatusBadRequest, "The image is not valid base64.")
		return
	}
	if len(image) < 64 || len(image) > maxUploadBytes {
		writeError(w, http.StatusBadRequest, "The image must be between 64 bytes and 3 MB.")
		return
	}
	if !strings.HasPrefix(string(image[:len(pngMagic)]), string(pngMagic)) {
		writeError(w, http.StatusBadRequest, "Only PNG images are accepted.")
		return
	}

	width, height := req.Width, req.Height
	if width < 64 || width > 2048 {
		width = 1024
	}
	if height < 64 || height > 2048 {
		height = 1024
	}
	for i := 0; i < 5; i++ {
		id, err := newID()
		if err != nil {
			break
		}
		if _, exists := s.get(id); exists {
			continue
		}
		design := Design{
			ID:        id,
			Title:     title,
			Author:    author,
			VehicleID: req.VehicleID,
			Tags:      tags,
			Prompt:    prompt,
			Width:     width,
			Height:    height,
			CreatedAt: time.Now().UTC().Format(time.RFC3339),
		}
		imagePath := filepath.Join(s.dir, "images", id+".png")
		if err := os.WriteFile(imagePath, image, 0o644); err != nil {
			log.Printf("write image: %v", err)
			writeError(w, http.StatusInternalServerError, "Could not save the image.")
			return
		}
		meta, _ := json.MarshalIndent(design, "", "  ")
		metaPath := filepath.Join(s.dir, "designs", id+".json")
		if err := os.WriteFile(metaPath, meta, 0o644); err != nil {
			_ = os.Remove(imagePath)
			log.Printf("write meta: %v", err)
			writeError(w, http.StatusInternalServerError, "Could not save the design.")
			return
		}
		s.mu.Lock()
		s.designs[id] = design
		s.mu.Unlock()
		writeJSON(w, http.StatusCreated, design)
		return
	}
	writeError(w, http.StatusInternalServerError, "Could not allocate an id.")
}

func (s *store) handleDesign(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		writeError(w, http.StatusMethodNotAllowed, "method not allowed")
		return
	}
	rest := strings.TrimPrefix(r.URL.Path, "/api/designs/")
	if rest == "" || strings.Contains(rest, "/") {
		writeError(w, http.StatusNotFound, "not found")
		return
	}
	if strings.HasSuffix(rest, ".png") {
		id := strings.TrimSuffix(rest, ".png")
		if !isHexID(id) {
			writeError(w, http.StatusNotFound, "not found")
			return
		}
		if _, ok := s.get(id); !ok {
			writeError(w, http.StatusNotFound, "not found")
			return
		}
		w.Header().Set("Content-Type", "image/png")
		w.Header().Set("Cache-Control", "public, max-age=31536000, immutable")
		w.Header().Set("X-Content-Type-Options", "nosniff")
		http.ServeFile(w, r, filepath.Join(s.dir, "images", id+".png"))
		return
	}
	if !isHexID(rest) {
		writeError(w, http.StatusNotFound, "not found")
		return
	}
	design, ok := s.get(rest)
	if !ok {
		writeError(w, http.StatusNotFound, "not found")
		return
	}
	writeJSON(w, http.StatusOK, design)
}

func isHexID(id string) bool {
	if len(id) != 16 {
		return false
	}
	for _, r := range id {
		if !((r >= '0' && r <= '9') || (r >= 'a' && r <= 'f')) {
			return false
		}
	}
	return true
}

func main() {
	addr := flag.String("addr", "127.0.0.1:8791", "listen address")
	data := flag.String("data", "/var/lib/tesla-wraps/gallery", "data directory")
	flag.Parse()

	s, err := newStore(*data)
	if err != nil {
		log.Fatalf("gallery store: %v", err)
	}

	mux := http.NewServeMux()
	mux.HandleFunc("/api/health", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "text/plain")
		_, _ = fmt.Fprintln(w, "ok")
	})
	mux.HandleFunc("/api/designs", func(w http.ResponseWriter, r *http.Request) {
		if r.Method == http.MethodGet {
			s.handleList(w, r)
			return
		}
		s.handlePublish(w, r)
	})
	mux.HandleFunc("/api/designs/", s.handleDesign)

	server := &http.Server{
		Addr:              *addr,
		Handler:           mux,
		ReadHeaderTimeout: 10 * time.Second,
		ReadTimeout:       30 * time.Second,
		WriteTimeout:      30 * time.Second,
		IdleTimeout:       60 * time.Second,
	}
	log.Printf("galleryd listening on %s (data %s)", *addr, *data)
	if err := server.ListenAndServe(); err != nil {
		log.Fatal(err)
	}
}
