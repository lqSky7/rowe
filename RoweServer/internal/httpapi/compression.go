package httpapi

import (
	"compress/gzip"
	"io"
	"net/http"
	"strings"
	"sync"
)

var gzipWriterPool = sync.Pool{
	New: func() any {
		w, _ := gzip.NewWriterLevel(io.Discard, gzip.BestSpeed)
		return w
	},
}

type gzipResponseWriter struct {
	http.ResponseWriter
	gz          *gzip.Writer
	wroteHeader bool
}

func (g *gzipResponseWriter) WriteHeader(code int) {
	if g.wroteHeader {
		return
	}
	g.wroteHeader = true
	g.Header().Del("Content-Length")
	g.Header().Set("Content-Encoding", "gzip")
	g.Header().Add("Vary", "Accept-Encoding")
	g.ResponseWriter.WriteHeader(code)
}

func (g *gzipResponseWriter) Write(b []byte) (int, error) {
	if !g.wroteHeader {
		g.WriteHeader(http.StatusOK)
	}
	return g.gz.Write(b)
}

func (g *gzipResponseWriter) Flush() {
	_ = g.gz.Flush()
	if f, ok := g.ResponseWriter.(http.Flusher); ok {
		f.Flush()
	}
}

func (g *gzipResponseWriter) Unwrap() http.ResponseWriter {
	return g.ResponseWriter
}

type limitedGzipReadCloser struct {
	gz   *gzip.Reader
	orig io.Closer
	lim  io.Reader
}

func (l *limitedGzipReadCloser) Read(p []byte) (int, error) {
	return l.lim.Read(p)
}

func (l *limitedGzipReadCloser) Close() error {
	err1 := l.gz.Close()
	err2 := l.orig.Close()
	if err1 != nil {
		return err1
	}
	return err2
}

// gzipMiddleware transparently decompresses gzip request bodies (Content-Encoding: gzip)
// and compresses JSON responses with gzip.BestSpeed when the client supports gzip.
// SSE streaming endpoints (/api/v1/sync/events) are always bypassed.
func gzipMiddleware(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("X-Rowe-Accepts-Gzip", "1")

		// Never wrap SSE streaming responses.
		if r.URL.Path == "/api/v1/sync/events" || strings.Contains(r.Header.Get("Accept"), "text/event-stream") {
			next.ServeHTTP(w, r)
			return
		}

		// Transparently decompress gzip request payloads (bounded to prevent zip bombs).
		if strings.EqualFold(strings.TrimSpace(r.Header.Get("Content-Encoding")), "gzip") && r.Body != nil {
			gzr, err := gzip.NewReader(r.Body)
			if err != nil {
				writeError(w, http.StatusBadRequest, "invalid gzip request body")
				return
			}
			r.Body = &limitedGzipReadCloser{
				gz:   gzr,
				orig: r.Body,
				lim:  io.LimitReader(gzr, maxBodyBytes+1),
			}
			r.Header.Del("Content-Encoding")
			r.ContentLength = -1
		}

		// Compress responses if client accepts gzip.
		if !strings.Contains(r.Header.Get("Accept-Encoding"), "gzip") {
			next.ServeHTTP(w, r)
			return
		}

		gzw := gzipWriterPool.Get().(*gzip.Writer)
		gzw.Reset(w)
		grw := &gzipResponseWriter{ResponseWriter: w, gz: gzw}
		defer func() {
			if grw.wroteHeader {
				_ = gzw.Close()
			}
			gzw.Reset(io.Discard)
			gzipWriterPool.Put(gzw)
		}()

		next.ServeHTTP(grw, r)
	})
}
