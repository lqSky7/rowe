package httpapi

import (
	"bytes"
	"encoding/json"
	"io"
	"net/http"
	"sync"
)

const maxBodyBytes = 10 << 20 // 10 MiB max request body

var jsonDecodeBufPool = sync.Pool{
	New: func() any {
		return bytes.NewBuffer(make([]byte, 0, 8192))
	},
}

func writeJSON(w http.ResponseWriter, status int, payload any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(payload)
}

func writeError(w http.ResponseWriter, status int, message string) {
	writeJSON(w, status, map[string]string{"error": message})
}

func decodeJSON(w http.ResponseWriter, r *http.Request, dst any) bool {
	r.Body = http.MaxBytesReader(w, r.Body, maxBodyBytes)
	buf := jsonDecodeBufPool.Get().(*bytes.Buffer)
	buf.Reset()
	defer func() {
		// Don't retain multi-megabyte buffers indefinitely in the pool.
		if buf.Cap() <= 256*1024 {
			buf.Reset()
			jsonDecodeBufPool.Put(buf)
		}
	}()
	if _, err := io.Copy(buf, r.Body); err != nil {
		writeError(w, http.StatusBadRequest, "invalid JSON payload")
		return false
	}
	if err := json.Unmarshal(buf.Bytes(), dst); err != nil {
		writeError(w, http.StatusBadRequest, "invalid JSON payload")
		return false
	}
	return true
}
