package httpapi

import (
	"bytes"
	"compress/gzip"
	"io"
	"net/http"
	"strings"
	"sync"
)

const gzipMinResponseBytes = 512

var gzipWriterPool = sync.Pool{
	New: func() any {
		w, _ := gzip.NewWriterLevel(io.Discard, gzip.BestSpeed)
		return w
	},
}

var gzipReaderPool = sync.Pool{}

var gzipResponseWriterPool = sync.Pool{
	New: func() any {
		return &gzipResponseWriter{}
	},
}

type gzipResponseWriter struct {
	http.ResponseWriter
	gz          *gzip.Writer
	buf         bytes.Buffer
	statusCode  int
	wroteHeader bool
	decided     bool
	useGzip     bool
}

func statusAllowsBody(code int) bool {
	if code >= 100 && code < 200 {
		return false
	}
	return code != http.StatusNoContent && code != http.StatusNotModified
}

func (g *gzipResponseWriter) WriteHeader(code int) {
	if g.wroteHeader {
		return
	}
	g.wroteHeader = true
	g.statusCode = code
	if !statusAllowsBody(code) || g.Header().Get("Content-Encoding") != "" ||
		strings.Contains(g.Header().Get("Content-Type"), "text/event-stream") {
		g.decided = true
		g.useGzip = false
		g.ResponseWriter.WriteHeader(code)
	}
}

func (g *gzipResponseWriter) startGzip() {
	g.decided = true
	g.useGzip = true
	if g.statusCode == 0 {
		g.statusCode = http.StatusOK
	}
	g.Header().Del("Content-Length")
	g.Header().Set("Content-Encoding", "gzip")
	g.Header().Add("Vary", "Accept-Encoding")
	g.ResponseWriter.WriteHeader(g.statusCode)
	gzw := gzipWriterPool.Get().(*gzip.Writer)
	gzw.Reset(g.ResponseWriter)
	g.gz = gzw
}

func (g *gzipResponseWriter) Write(b []byte) (int, error) {
	if !g.wroteHeader {
		g.WriteHeader(http.StatusOK)
	}
	if !statusAllowsBody(g.statusCode) {
		return 0, nil
	}
	if g.decided {
		if g.useGzip {
			return g.gz.Write(b)
		}
		return g.ResponseWriter.Write(b)
	}
	// Buffer up to gzipMinResponseBytes so tiny responses (e.g. compact push ACKs) skip gzip CPU & framing overhead.
	if g.buf.Len()+len(b) >= gzipMinResponseBytes {
		g.startGzip()
		if g.buf.Len() > 0 {
			if _, err := g.gz.Write(g.buf.Bytes()); err != nil {
				return 0, err
			}
			g.buf.Reset()
		}
		return g.gz.Write(b)
	}
	return g.buf.Write(b)
}

func (g *gzipResponseWriter) finish() {
	if g.decided {
		if g.useGzip && g.gz != nil {
			_ = g.gz.Close()
			g.gz.Reset(io.Discard)
			gzipWriterPool.Put(g.gz)
			g.gz = nil
		}
		return
	}
	if !g.wroteHeader {
		return
	}
	// Small or empty response: emit uncompressed without Content-Encoding: gzip.
	if g.statusCode == 0 {
		g.statusCode = http.StatusOK
	}
	g.ResponseWriter.WriteHeader(g.statusCode)
	if g.buf.Len() > 0 {
		_, _ = g.ResponseWriter.Write(g.buf.Bytes())
		g.buf.Reset()
	}
}

func (g *gzipResponseWriter) Flush() {
	if !g.decided {
		g.decided = true
		g.useGzip = false
		if g.statusCode == 0 {
			g.statusCode = http.StatusOK
		}
		g.ResponseWriter.WriteHeader(g.statusCode)
		if g.buf.Len() > 0 {
			_, _ = g.ResponseWriter.Write(g.buf.Bytes())
			g.buf.Reset()
		}
	} else if g.useGzip && g.gz != nil {
		_ = g.gz.Flush()
	}
	if f, ok := g.ResponseWriter.(http.Flusher); ok {
		f.Flush()
	}
}

func (g *gzipResponseWriter) Unwrap() http.ResponseWriter {
	return g.ResponseWriter
}

type pooledGzipReadCloser struct {
	gz   *gzip.Reader
	orig io.Closer
	lim  io.Reader
}

func (l *pooledGzipReadCloser) Read(p []byte) (int, error) {
	return l.lim.Read(p)
}

func (l *pooledGzipReadCloser) Close() error {
	err1 := l.gz.Close()
	gzipReaderPool.Put(l.gz)
	err2 := l.orig.Close()
	if err1 != nil {
		return err1
	}
	return err2
}

// gzipMiddleware transparently decompresses gzip request bodies (Content-Encoding: gzip)
// using a pooled reader with zip-bomb bounds, and compresses responses >= 512B with gzip.BestSpeed
// while preserving strict HTTP semantics for HEAD, 1xx, 204, 304, empty bodies, and SSE streams.
func gzipMiddleware(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("X-Rowe-Accepts-Gzip", "1")

		// Never wrap SSE streaming responses or HEAD requests.
		if r.Method == http.MethodHead ||
			r.URL.Path == "/api/v1/sync/events" ||
			strings.Contains(r.Header.Get("Accept"), "text/event-stream") {
			next.ServeHTTP(w, r)
			return
		}

		// Transparently decompress gzip request payloads (bounded both compressed and decompressed to prevent zip bombs).
		if strings.EqualFold(strings.TrimSpace(r.Header.Get("Content-Encoding")), "gzip") && r.Body != nil {
			limitedRaw := io.LimitReader(r.Body, maxBodyBytes+1)
			var gzr *gzip.Reader
			var err error
			if pooled := gzipReaderPool.Get(); pooled != nil {
				gzr = pooled.(*gzip.Reader)
				err = gzr.Reset(limitedRaw)
				if err != nil {
					gzipReaderPool.Put(gzr)
				}
			} else {
				gzr, err = gzip.NewReader(limitedRaw)
			}
			if err != nil {
				writeError(w, http.StatusBadRequest, "invalid gzip request body")
				return
			}
			r.Body = &pooledGzipReadCloser{
				gz:   gzr,
				orig: r.Body,
				lim:  io.LimitReader(gzr, maxBodyBytes+1),
			}
			r.Header.Del("Content-Encoding")
			r.ContentLength = -1
		}

		if !strings.Contains(r.Header.Get("Accept-Encoding"), "gzip") {
			next.ServeHTTP(w, r)
			return
		}

		grw := gzipResponseWriterPool.Get().(*gzipResponseWriter)
		grw.ResponseWriter = w
		grw.gz = nil
		grw.buf.Reset()
		grw.statusCode = 0
		grw.wroteHeader = false
		grw.decided = false
		grw.useGzip = false
		defer func() {
			grw.finish()
			grw.ResponseWriter = nil
			grw.buf.Reset()
			gzipResponseWriterPool.Put(grw)
		}()
		next.ServeHTTP(grw, r)
	})
}
