package main

import (
	"bufio"
	"bytes"
	"compress/gzip"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"math/rand"
	"net"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"time"
)

type syncDoc struct {
	ID               string  `json:"id"`
	SpaceID          string  `json:"spaceId"`
	FolderID         string  `json:"folderId,omitempty"`
	Title            string  `json:"title"`
	IsLocked         bool    `json:"isLocked"`
	PayloadJSON      string  `json:"payloadJson,omitempty"`
	EncryptedPayload string  `json:"encryptedPayload,omitempty"`
	IsStarred        bool    `json:"isStarred"`
	IsTrashed        bool    `json:"isTrashed"`
	Version          int64   `json:"version,omitempty"`
	BaseVersion      int64   `json:"baseVersion,omitempty"`
	UpdatedAt        string  `json:"updatedAt,omitempty"`
	DeletedAt        *string `json:"deletedAt,omitempty"`
}

func freePort() int {
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		panic(err)
	}
	defer ln.Close()
	return ln.Addr().(*net.TCPAddr).Port
}

func startServer(binPath, dbPath string) (string, func()) {
	port := freePort()
	addr := fmt.Sprintf("127.0.0.1:%d", port)
	cmd := exec.Command(binPath)
	cmd.Env = append(os.Environ(),
		"ROWE_ADDR="+addr,
		"ROWE_DB_PATH="+dbPath,
		"ROWE_JWT_SECRET=0123456789abcdef0123456789abcdef0123456789abcdef",
		"ROWE_RATE_LIMIT_PER_MIN=100000",
		"ROWE_AUTH_RATE_PER_MIN=10000",
	)
	var out bytes.Buffer
	cmd.Stdout = &out
	cmd.Stderr = &out
	if err := cmd.Start(); err != nil {
		panic(err)
	}
	baseURL := "http://" + addr
	client := &http.Client{Timeout: 2 * time.Second}
	for i := 0; i < 80; i++ {
		resp, err := client.Get(baseURL + "/healthz")
		if err == nil && resp.StatusCode == 200 {
			resp.Body.Close()
			return baseURL, func() {
				_ = cmd.Process.Kill()
				_ = cmd.Wait()
			}
		}
		time.Sleep(50 * time.Millisecond)
	}
	_ = cmd.Process.Kill()
	panic("server failed to start: " + out.String())
}

func doReq(client *http.Client, method, url, token, deviceID, ifNoneMatch string, body []byte, gzBody bool) (int, http.Header, []byte, int, error) {
	var bodyReader io.Reader
	if body != nil {
		if gzBody {
			var buf bytes.Buffer
			gw, _ := gzip.NewWriterLevel(&buf, gzip.BestSpeed)
			_, _ = gw.Write(body)
			_ = gw.Close()
			bodyReader = &buf
		} else {
			bodyReader = bytes.NewReader(body)
		}
	}
	req, err := http.NewRequest(method, url, bodyReader)
	if err != nil {
		return 0, nil, nil, 0, err
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Accept-Encoding", "gzip")
	if token != "" {
		req.Header.Set("Authorization", "Bearer "+token)
	}
	if deviceID != "" {
		req.Header.Set("X-Rowe-Device-Id", deviceID)
	}
	if ifNoneMatch != "" {
		req.Header.Set("If-None-Match", ifNoneMatch)
	}
	if gzBody {
		req.Header.Set("Content-Encoding", "gzip")
	}
	resp, err := client.Do(req)
	if err != nil {
		return 0, nil, nil, 0, err
	}
	defer resp.Body.Close()
	rawWire, err := io.ReadAll(resp.Body)
	if err != nil {
		return resp.StatusCode, resp.Header, nil, 0, err
	}
	wireLen := len(rawWire)
	decoded := rawWire
	if strings.EqualFold(resp.Header.Get("Content-Encoding"), "gzip") && len(rawWire) > 0 {
		gr, err := gzip.NewReader(bytes.NewReader(rawWire))
		if err != nil {
			return resp.StatusCode, resp.Header, rawWire, wireLen, fmt.Errorf("gzip decode failed: %w", err)
		}
		decoded, err = io.ReadAll(gr)
		_ = gr.Close()
		if err != nil {
			return resp.StatusCode, resp.Header, rawWire, wireLen, err
		}
	}
	return resp.StatusCode, resp.Header, decoded, wireLen, nil
}

func buildWorkspaceDocs() []syncDoc {
	docs := make([]syncDoc, 0, 250)
	mediaRaw := make([]byte, 120_000)
	for i := range mediaRaw {
		mediaRaw[i] = byte((i*31 + 17) ^ (i >> 3))
	}
	mediaB64 := base64.StdEncoding.EncodeToString(mediaRaw)

	for i := 0; i < 250; i++ {
		id := fmt.Sprintf("doc-%03d", i)
		var payload string
		switch {
		case i < 15:
			payload = fmt.Sprintf(`{"blocks":[{"id":"b-%d-1","content":"Photo note %d with embedded media","imageBase64":"%s","updatedAt":"2026-12-13T10:00:00.000Z"}]}`, i, i, mediaB64)
		case i < 45:
			id = fmt.Sprintf("tasks-day-2026-11-%02d", (i-15)+1)
			var b strings.Builder
			b.WriteByte('[')
			for t := 0; t < 15; t++ {
				if t > 0 {
					b.WriteByte(',')
				}
				fmt.Fprintf(&b, `{"id":"t-%d-%d","content":"Task item %d for day %d","listStyle":"todo","task":{"state":%d,"isInbox":true},"sortOrder":%d,"updatedAt":"2026-12-13T10:00:00.000Z"}`, i, t, t, i, t%2, t*1000)
			}
			b.WriteByte(']')
			payload = b.String()
		case i < 65:
			payload = fmt.Sprintf(`{"blocks":[{"id":"cb-%d-1","content":"Lecture %d notes: distributed consensus, WAL checkpoints, CRDTs, and state machines.","updatedAt":"2026-12-13T10:00:00.000Z"}],"isClassDocument":true,"classCardStyle":{"code":"CS%03d","accentHex":"#3B82F6"}}`, i, i, 100+i)
		default:
			var b strings.Builder
			b.WriteString(`{"blocks":[`)
			for k := 0; k < 25; k++ {
				if k > 0 {
					b.WriteByte(',')
				}
				fmt.Fprintf(&b, `{"id":"blk-%d-%d","content":"Paragraph %d in document %d describing sync architecture, benchmarks, and multi-device editing ergonomics.","updatedAt":"2026-12-13T10:00:00.000Z"}`, i, k, k, i)
			}
			b.WriteString(`]}`)
			payload = b.String()
		}
		docs = append(docs, syncDoc{
			ID:          id,
			SpaceID:     "space-main",
			Title:       fmt.Sprintf("Workspace Document %03d", i),
			PayloadJSON: payload,
		})
	}
	return docs
}

func canonicalHash(docs []syncDoc) string {
	cp := make([]syncDoc, len(docs))
	copy(cp, docs)
	sort.Slice(cp, func(i, j int) bool { return cp[i].ID < cp[j].ID })
	h := sha256.New()
	for _, d := range cp {
		del := ""
		if d.DeletedAt != nil {
			del = "deleted"
		}
		fmt.Fprintf(h, "%s|%s|%s|%v|%v|%v|%s|%s\n", d.ID, d.SpaceID, d.Title, d.IsLocked, d.IsStarred, d.IsTrashed, del, d.PayloadJSON)
	}
	return hex.EncodeToString(h.Sum(nil))
}

func runBenchmarkCycle(client *http.Client, baseURL, token string, docs []syncDoc) (time.Duration, map[string]time.Duration, int64, string) {
	breakdown := map[string]time.Duration{}
	var totalWire int64
	totalStart := time.Now()

	// 1. Cold full pull (250 docs ~4.5 MB)
	t0 := time.Now()
	code, _, body, wire, err := doReq(client, "GET", baseURL+"/api/v1/sync/pull?since=0", token, "dev-bench", "", nil, false)
	if err != nil || code != 200 {
		panic(fmt.Sprintf("full pull failed: %d %v", code, err))
	}
	breakdown["full_pull"] = time.Since(t0)
	totalWire += int64(wire)

	var pullResp struct {
		ServerTime int64     `json:"serverTime"`
		Documents  []syncDoc `json:"documents"`
	}
	if err := json.Unmarshal(body, &pullResp); err != nil {
		panic(fmt.Sprintf("full pull json decode failed: %v", err))
	}
	watermark := pullResp.ServerTime
	eqHash := canonicalHash(pullResp.Documents)

	// 2. 30 batch pushes (5 docs each: 1 media + 3 edited + 1 unchanged no-op)
	t0 = time.Now()
	for round := 0; round < 30; round++ {
		batch := make([]syncDoc, 0, 5)
		md := docs[round%15]
		md.Title = fmt.Sprintf("Media R%02d", round)
		batch = append(batch, md)
		for j := 0; j < 4; j++ {
			idx := 70 + ((round*4 + j) % 170)
			d := docs[idx]
			if j < 3 {
				d.Title = fmt.Sprintf("Updated R%02d Doc %03d", round, idx)
			}
			batch = append(batch, d)
		}
		raw, _ := json.Marshal(map[string]any{"documents": batch, "compactAck": true})
		code, _, respBody, w, err := doReq(client, "POST", baseURL+"/api/v1/sync/push", token, "dev-bench", "", raw, true)
		if err != nil || code != 200 {
			panic(fmt.Sprintf("push failed: %d %v %s", code, err, string(respBody)))
		}
		var pr struct {
			ServerTime int64     `json:"serverTime"`
			Documents  []syncDoc `json:"documents"`
		}
		if err := json.Unmarshal(respBody, &pr); err != nil || len(pr.Documents) != 5 {
			panic(fmt.Sprintf("push ack invalid: err=%v count=%d", err, len(pr.Documents)))
		}
		if pr.ServerTime > watermark {
			watermark = pr.ServerTime
		}
		totalWire += int64(w)
	}
	breakdown["batch_push_30x5"] = time.Since(t0)

	// 3. 100 incremental delta pulls (with ETag conditional validation if supported by server)
	t0 = time.Now()
	lastETag := ""
	for i := 0; i < 100; i++ {
		code, hdr, respBody, w, err := doReq(client, "GET", fmt.Sprintf("%s/api/v1/sync/pull?since=%d", baseURL, watermark), token, "dev-bench-2", lastETag, nil, false)
		if err != nil || (code != 200 && code != 304) {
			panic(fmt.Sprintf("delta pull failed: %d %v", code, err))
		}
		if et := hdr.Get("ETag"); et != "" {
			lastETag = et
		}
		if code == 200 {
			var pr struct {
				ServerTime int64 `json:"serverTime"`
			}
			_ = json.Unmarshal(respBody, &pr)
			if pr.ServerTime > watermark {
				watermark = pr.ServerTime
			}
		}
		totalWire += int64(w)
	}
	breakdown["delta_pull_100x"] = time.Since(t0)

	// 4. 100 single-doc SSE fetches
	t0 = time.Now()
	for i := 0; i < 100; i++ {
		id := docs[70+(i%100)].ID
		code, _, respBody, w, err := doReq(client, "GET", fmt.Sprintf("%s/api/v1/documents/%s?since=%d", baseURL, id, watermark), token, "dev-bench-2", "", nil, false)
		if err != nil || code != 200 {
			panic(fmt.Sprintf("single doc get failed: %d %v", code, err))
		}
		var gr struct {
			Document syncDoc `json:"document"`
		}
		if err := json.Unmarshal(respBody, &gr); err != nil || gr.Document.ID != id {
			panic(fmt.Sprintf("single doc mismatch: got %q want %q", gr.Document.ID, id))
		}
		totalWire += int64(w)
	}
	breakdown["single_doc_100x"] = time.Since(t0)

	// 5. Concurrent multi-device workload: 6 goroutines × 25 ops
	t0 = time.Now()
	var wg sync.WaitGroup
	var wireMu sync.Mutex
	for g := 0; g < 6; g++ {
		wg.Add(1)
		go func(worker int) {
			defer wg.Done()
			for k := 0; k < 25; k++ {
				if k%5 == 0 {
					d := docs[70+worker*25+k]
					d.Title = fmt.Sprintf("Conc W%d K%d", worker, k)
					raw, _ := json.Marshal(map[string]any{"documents": []syncDoc{d}, "compactAck": true})
					c, _, _, w, e := doReq(client, "POST", baseURL+"/api/v1/sync/push", token, fmt.Sprintf("dev-c-%d", worker), "", raw, true)
					if e != nil || c != 200 {
						panic(fmt.Sprintf("conc push failed: %d %v", c, e))
					}
					wireMu.Lock()
					totalWire += int64(w)
					wireMu.Unlock()
				} else {
					c, _, _, w, e := doReq(client, "GET", fmt.Sprintf("%s/api/v1/sync/pull?since=%d", baseURL, watermark), token, fmt.Sprintf("dev-c-%d", worker), "", nil, false)
					if e != nil || c != 200 {
						panic(fmt.Sprintf("conc pull failed: %d %v", c, e))
					}
					wireMu.Lock()
					totalWire += int64(w)
					wireMu.Unlock()
				}
			}
		}(g)
	}
	wg.Wait()
	breakdown["concurrent_6x25"] = time.Since(t0)

	// Restore baseline state so every timed run is identical
	restore := make([]syncDoc, 0, 195)
	restore = append(restore, docs[0:15]...)
	restore = append(restore, docs[70:250]...)
	restoreRaw, _ := json.Marshal(map[string]any{"documents": restore, "compactAck": true})
	_, _, _, _, _ = doReq(client, "POST", baseURL+"/api/v1/sync/push", token, "dev-restore", "", restoreRaw, true)

	return time.Since(totalStart), breakdown, totalWire, eqHash
}

// Held-out randomized concurrent workload: verifies zero dropped writes, valid delete tombstones, and exact final state.
func runHeldOutWorkload(binPath string) error {
	tmpDir, err := os.MkdirTemp("", "rowe-heldout-*")
	if err != nil {
		return err
	}
	defer os.RemoveAll(tmpDir)

	baseURL, cleanup := startServer(binPath, filepath.Join(tmpDir, "heldout.db"))
	defer cleanup()

	client := &http.Client{
		Timeout: 15 * time.Second,
		Transport: &http.Transport{
			DisableCompression:  true,
			MaxIdleConns:        32,
			MaxIdleConnsPerHost: 32,
		},
	}

	regRaw, _ := json.Marshal(map[string]any{
		"email": "achubadyal4@gmail.com", "password": "HeldOutPass12345!", "displayName": "HeldOut", "device": "HeldOutRunner",
	})
	code, _, body, _, err := doReq(client, "POST", baseURL+"/api/v1/auth/register", "", "dev-ho", "", regRaw, false)
	if err != nil || code != 201 {
		return fmt.Errorf("heldout register failed: %d %v", code, err)
	}
	var auth struct {
		AccessToken string `json:"accessToken"`
	}
	_ = json.Unmarshal(body, &auth)
	tok := auth.AccessToken

	rng := rand.New(rand.NewSource(20261213))
	expected := make(map[string]string, 40)
	deleted := make(map[string]bool)

	// 40 held-out docs mutated in randomized order + 5 deleted
	for step := 0; step < 80; step++ {
		idx := rng.Intn(40)
		id := fmt.Sprintf("ho-doc-%02d", idx)
		title := fmt.Sprintf("HeldOut-%d-%d", idx, step)
		payload := fmt.Sprintf(`{"blocks":[{"id":"hb-%d","content":"step=%d rand=%d"}]}`, idx, step, rng.Intn(100000))
		raw, _ := json.Marshal(map[string]any{"documents": []syncDoc{{ID: id, SpaceID: "ho-space", Title: title, PayloadJSON: payload}}})
		c, _, _, _, e := doReq(client, "POST", baseURL+"/api/v1/sync/push", tok, "dev-ho", "", raw, step%2 == 0)
		if e != nil || c != 200 {
			return fmt.Errorf("heldout push failed: %d %v", c, e)
		}
		expected[id] = title + "|" + payload
		deleted[id] = false
	}
	for i := 0; i < 5; i++ {
		id := fmt.Sprintf("ho-doc-%02d", i)
		c, _, _, _, e := doReq(client, "DELETE", baseURL+"/api/v1/documents/"+id, tok, "dev-ho", "", nil, false)
		if e != nil || c != 200 {
			return fmt.Errorf("heldout delete failed: %d %v", c, e)
		}
		deleted[id] = true
	}

	c, _, pullBody, _, e := doReq(client, "GET", baseURL+"/api/v1/sync/pull?since=0", tok, "dev-ho-2", "", nil, false)
	if e != nil || c != 200 {
		return fmt.Errorf("heldout pull failed: %d %v", c, e)
	}
	var pr struct {
		Documents []syncDoc `json:"documents"`
	}
	if err := json.Unmarshal(pullBody, &pr); err != nil {
		return err
	}
	got := make(map[string]syncDoc, len(pr.Documents))
	for _, d := range pr.Documents {
		got[d.ID] = d
	}
	for id, want := range expected {
		d, ok := got[id]
		if !ok {
			return fmt.Errorf("heldout missing doc %s", id)
		}
		if deleted[id] {
			if d.DeletedAt == nil {
				return fmt.Errorf("heldout doc %s expected deleted tombstone", id)
			}
			continue
		}
		if d.Title+"|"+d.PayloadJSON != want {
			return fmt.Errorf("heldout doc %s content mismatch", id)
		}
	}
	return nil
}

func runReliabilityInvariants(binPath string, repeats int) (int, int, []string) {
	tmpDir, err := os.MkdirTemp("", "rowe-rel-*")
	if err != nil {
		panic(err)
	}
	defer os.RemoveAll(tmpDir)

	baseURL, cleanup := startServer(binPath, filepath.Join(tmpDir, "rel.db"))
	defer cleanup()

	client := &http.Client{
		Timeout: 15 * time.Second,
		Transport: &http.Transport{
			DisableCompression:  true,
			MaxIdleConns:        32,
			MaxIdleConnsPerHost: 32,
		},
	}

	regRaw, _ := json.Marshal(map[string]any{
		"email": "cafkeemail@gmail.com", "password": "RelPassword12345!", "displayName": "Rel User", "device": "RelRunner",
	})
	code, _, body, _, err := doReq(client, "POST", baseURL+"/api/v1/auth/register", "", "dev-rel", "", regRaw, false)
	if err != nil || code != 201 {
		panic(fmt.Sprintf("rel register failed: %d %v", code, err))
	}
	var auth struct {
		AccessToken string `json:"accessToken"`
	}
	_ = json.Unmarshal(body, &auth)
	tok := auth.AccessToken

	type invariant struct {
		name string
		fn   func(iter int) (bool, string)
	}

	invariants := []invariant{
		{
			name: "1. OCC concurrent same-doc protection",
			fn: func(iter int) (bool, string) {
				id := fmt.Sprintf("occ-%d", iter)
				raw1, _ := json.Marshal(map[string]any{"documents": []syncDoc{{ID: id, SpaceID: "s1", Title: "v1", PayloadJSON: `{"blocks":[{"id":"b1","content":"v1"}]}`}}})
				_, _, b1, _, _ := doReq(client, "POST", baseURL+"/api/v1/sync/push", tok, "dev-a", "", raw1, false)
				var r1 struct {
					Documents []syncDoc `json:"documents"`
				}
				_ = json.Unmarshal(b1, &r1)
				v1 := r1.Documents[0].Version

				raw2, _ := json.Marshal(map[string]any{"documents": []syncDoc{{ID: id, SpaceID: "s1", Title: "v2-from-B", PayloadJSON: `{"blocks":[{"id":"b1","content":"v2-from-B"}]}`}}})
				_, _, _, _, _ = doReq(client, "POST", baseURL+"/api/v1/sync/push", tok, "dev-b", "", raw2, false)

				rawStale, _ := json.Marshal(map[string]any{
					"fastPush": true,
					"documents": []map[string]any{{
						"id": id, "spaceId": "s1", "title": "stale-from-A",
						"payloadJson": `{"blocks":[{"id":"b1","content":"stale-from-A"}]}`,
						"baseVersion": v1,
					}},
				})
				_, _, pushResp, _, _ := doReq(client, "POST", baseURL+"/api/v1/sync/push", tok, "dev-a", "", rawStale, false)
				var pr struct {
					Conflicts []syncDoc `json:"conflicts"`
				}
				_ = json.Unmarshal(pushResp, &pr)

				_, _, getBody, _, _ := doReq(client, "GET", baseURL+"/api/v1/documents/"+id, tok, "dev-b", "", nil, false)
				var gr struct {
					Document syncDoc `json:"document"`
				}
				_ = json.Unmarshal(getBody, &gr)
				ok := gr.Document.Title == "v2-from-B" && len(pr.Conflicts) == 1 && pr.Conflicts[0].ID == id
				return ok, fmt.Sprintf("serverTitle=%q conflicts=%d", gr.Document.Title, len(pr.Conflicts))
			},
		},
		{
			name: "2. OCC concurrent first-write deterministic doc",
			fn: func(iter int) (bool, string) {
				id := fmt.Sprintf("tasks-day-occ-%d", iter)
				rawB, _ := json.Marshal(map[string]any{"documents": []syncDoc{{ID: id, SpaceID: "s1", Title: "Day Tasks", PayloadJSON: `[{"id":"tb","content":"from B"}]`}}})
				_, _, _, _, _ = doReq(client, "POST", baseURL+"/api/v1/sync/push", tok, "dev-b", "", rawB, false)

				// Device A never saw this day doc (baseVersion=0) and attempts fastPush
				rawA, _ := json.Marshal(map[string]any{
					"fastPush": true,
					"documents": []map[string]any{{
						"id": id, "spaceId": "s1", "title": "Day Tasks",
						"payloadJson": `[{"id":"ta","content":"from A"}]`,
						"baseVersion": 0,
					}},
				})
				_, _, respA, _, _ := doReq(client, "POST", baseURL+"/api/v1/sync/push", tok, "dev-a", "", rawA, false)
				var pr struct {
					Conflicts []syncDoc `json:"conflicts"`
				}
				_ = json.Unmarshal(respA, &pr)
				_, _, getBody, _, _ := doReq(client, "GET", baseURL+"/api/v1/documents/"+id, tok, "dev-b", "", nil, false)
				var gr struct {
					Document syncDoc `json:"document"`
				}
				_ = json.Unmarshal(getBody, &gr)
				ok := strings.Contains(gr.Document.PayloadJSON, "from B") && len(pr.Conflicts) == 1
				return ok, fmt.Sprintf("preservedB=%v conflicts=%d", strings.Contains(gr.Document.PayloadJSON, "from B"), len(pr.Conflicts))
			},
		},
		{
			name: "3. Push watermark safety (no skipped remote doc)",
			fn: func(iter int) (bool, string) {
				_, _, pullB, _, _ := doReq(client, "GET", baseURL+"/api/v1/sync/pull?since=0", tok, "dev-a", "", nil, false)
				var pr struct {
					ServerTime int64 `json:"serverTime"`
				}
				_ = json.Unmarshal(pullB, &pr)
				since := pr.ServerTime
				time.Sleep(2 * time.Millisecond)

				idB := fmt.Sprintf("wm-b-%d", iter)
				idA := fmt.Sprintf("wm-a-%d", iter)
				rawB, _ := json.Marshal(map[string]any{"documents": []syncDoc{{ID: idB, SpaceID: "s1", Title: "B", PayloadJSON: "{}"}}})
				_, _, _, _, _ = doReq(client, "POST", baseURL+"/api/v1/sync/push", tok, "dev-b", "", rawB, false)
				time.Sleep(2 * time.Millisecond)

				rawA, _ := json.Marshal(map[string]any{
					"sinceMs":  since,
					"fastPush": true,
					"documents": []syncDoc{{ID: idA, SpaceID: "s1", Title: "A", PayloadJSON: "{}"}},
				})
				_, _, respA, _, _ := doReq(client, "POST", baseURL+"/api/v1/sync/push", tok, "dev-a", "", rawA, false)
				var prA struct {
					WatermarkSafe bool      `json:"watermarkSafe"`
					RemoteUpdates []syncDoc `json:"remoteUpdates"`
					HasMoreRemote bool      `json:"hasMoreRemoteChanges"`
				}
				_ = json.Unmarshal(respA, &prA)
				sawB := false
				for _, u := range prA.RemoteUpdates {
					if u.ID == idB {
						sawB = true
					}
				}
				ok := sawB || (prA.HasMoreRemote && !prA.WatermarkSafe)
				return ok, fmt.Sprintf("sawB=%v hasMore=%v wmSafe=%v", sawB, prA.HasMoreRemote, prA.WatermarkSafe)
			},
		},
		{
			name: "4. Single-doc GET watermarkSafe signal",
			fn: func(iter int) (bool, string) {
				_, _, pullB, _, _ := doReq(client, "GET", baseURL+"/api/v1/sync/pull?since=0", tok, "dev-a", "", nil, false)
				var pr struct {
					ServerTime int64 `json:"serverTime"`
				}
				_ = json.Unmarshal(pullB, &pr)
				since := pr.ServerTime
				time.Sleep(2 * time.Millisecond)

				id1 := fmt.Sprintf("sd-1-%d", iter)
				id2 := fmt.Sprintf("sd-2-%d", iter)
				raw1, _ := json.Marshal(map[string]any{"documents": []syncDoc{{ID: id1, SpaceID: "s1", Title: "1", PayloadJSON: "{}"}}})
				_, _, _, _, _ = doReq(client, "POST", baseURL+"/api/v1/sync/push", tok, "dev-b", "", raw1, false)
				raw2, _ := json.Marshal(map[string]any{"documents": []syncDoc{{ID: id2, SpaceID: "s1", Title: "2", PayloadJSON: "{}"}}})
				_, _, _, _, _ = doReq(client, "POST", baseURL+"/api/v1/sync/push", tok, "dev-b", "", raw2, false)

				_, _, resp2, _, _ := doReq(client, "GET", fmt.Sprintf("%s/api/v1/documents/%s?since=%d", baseURL, id2, since), tok, "dev-a", "", nil, false)
				var g2 map[string]any
				_ = json.Unmarshal(resp2, &g2)
				_, hasField := g2["watermarkSafe"]
				wmSafe, _ := g2["watermarkSafe"].(bool)

				// Now pull everything and push ONLY 1 doc; watermarkSafe MUST be true!
				_, _, pullAll, _, _ := doReq(client, "GET", baseURL+"/api/v1/sync/pull?since=0", tok, "dev-a", "", nil, false)
				var pr2 struct {
					ServerTime int64 `json:"serverTime"`
				}
				_ = json.Unmarshal(pullAll, &pr2)
				time.Sleep(2 * time.Millisecond)
				id3 := fmt.Sprintf("sd-3-%d", iter)
				raw3, _ := json.Marshal(map[string]any{"documents": []syncDoc{{ID: id3, SpaceID: "s1", Title: "3", PayloadJSON: "{}"}}})
				_, _, _, _, _ = doReq(client, "POST", baseURL+"/api/v1/sync/push", tok, "dev-b", "", raw3, false)
				_, _, resp3, _, _ := doReq(client, "GET", fmt.Sprintf("%s/api/v1/documents/%s?since=%d", baseURL, id3, pr2.ServerTime), tok, "dev-a", "", nil, false)
				var g3 map[string]any
				_ = json.Unmarshal(resp3, &g3)
				wmSafe3, _ := g3["watermarkSafe"].(bool)

				ok := hasField && !wmSafe && wmSafe3
				return ok, fmt.Sprintf("missedCase=%v caughtUpCase=%v", wmSafe, wmSafe3)
			},
		},
		{
			name: "5. Gzip protocol safety on HEAD and empty responses",
			fn: func(_ int) (bool, string) {
				req, _ := http.NewRequest("HEAD", baseURL+"/healthz", nil)
				req.Header.Set("Accept-Encoding", "gzip")
				resp, err := client.Do(req)
				if err != nil {
					return false, err.Error()
				}
				b, _ := io.ReadAll(resp.Body)
				resp.Body.Close()
				ce := resp.Header.Get("Content-Encoding")
				ok := len(b) == 0 && ce == ""
				return ok, fmt.Sprintf("status=%d bodyLen=%d ce=%q", resp.StatusCode, len(b), ce)
			},
		},
		{
			name: "6. Gzip request+response round-trip and zip-bomb rejection",
			fn: func(iter int) (bool, string) {
				bigPayload := `{"blocks":[{"id":"gz","content":"` + strings.Repeat("RoweSyncEnterprise ", 300) + `"}]}`
				raw, _ := json.Marshal(map[string]any{"documents": []syncDoc{{ID: fmt.Sprintf("gz-%d", iter), SpaceID: "s1", Title: "GZ", PayloadJSON: bigPayload}}})
				c, hdr, respBody, wireLen, err := doReq(client, "POST", baseURL+"/api/v1/sync/push", tok, "dev-gz", "", raw, true)
				if err != nil || c != 200 || hdr.Get("Content-Encoding") != "gzip" || wireLen >= len(respBody) {
					return false, fmt.Sprintf("roundtrip c=%d err=%v ce=%q wire=%d raw=%d", c, err, hdr.Get("Content-Encoding"), wireLen, len(respBody))
				}
				// Zip bomb: 11 MiB of 'A' compressed to ~12 KiB must be rejected with 400/413
				bomb := `{"documents":[{"id":"bomb","payloadJson":"` + strings.Repeat("A", 11*1024*1024) + `"}]}`
				c2, _, _, _, _ := doReq(client, "POST", baseURL+"/api/v1/sync/push", tok, "dev-gz", "", []byte(bomb), true)
				ok := c2 == 400 || c2 == 413
				return ok, fmt.Sprintf("bombStatus=%d", c2)
			},
		},
		{
			name: "7. Monotonic same-ms updatedAt & idempotent no-op",
			fn: func(iter int) (bool, string) {
				id := fmt.Sprintf("mono-%d", iter)
				raw1, _ := json.Marshal(map[string]any{"documents": []syncDoc{{ID: id, SpaceID: "s1", Title: "A", PayloadJSON: "{}"}}})
				raw2, _ := json.Marshal(map[string]any{"documents": []syncDoc{{ID: id, SpaceID: "s1", Title: "B", PayloadJSON: "{}"}}})
				raw3, _ := json.Marshal(map[string]any{"documents": []syncDoc{{ID: id, SpaceID: "s1", Title: "B", PayloadJSON: "{}"}}})
				_, _, b1, _, _ := doReq(client, "POST", baseURL+"/api/v1/sync/push", tok, "dev-a", "", raw1, false)
				_, _, b2, _, _ := doReq(client, "POST", baseURL+"/api/v1/sync/push", tok, "dev-a", "", raw2, false)
				_, _, b3, _, _ := doReq(client, "POST", baseURL+"/api/v1/sync/push", tok, "dev-a", "", raw3, false)
				var r1, r2, r3 struct {
					Documents []syncDoc `json:"documents"`
				}
				_ = json.Unmarshal(b1, &r1)
				_ = json.Unmarshal(b2, &r2)
				_ = json.Unmarshal(b3, &r3)
				t1, _ := time.Parse(time.RFC3339Nano, r1.Documents[0].UpdatedAt)
				t2, _ := time.Parse(time.RFC3339Nano, r2.Documents[0].UpdatedAt)
				ok := t2.After(t1) && r2.Documents[0].Version == r1.Documents[0].Version+1 && r3.Documents[0].Version == r2.Documents[0].Version && r3.Documents[0].UpdatedAt == r2.Documents[0].UpdatedAt
				return ok, fmt.Sprintf("v=%d->%d->%d t2>t1=%v", r1.Documents[0].Version, r2.Documents[0].Version, r3.Documents[0].Version, t2.After(t1))
			},
		},
		{
			name: "8. Conditional ETag / 304 Not Modified on unchanged pull",
			fn: func(iter int) (bool, string) {
				_, _, p1, _, _ := doReq(client, "GET", baseURL+"/api/v1/sync/pull?since=0", tok, "dev-a", "", nil, false)
				var pr struct {
					ServerTime int64 `json:"serverTime"`
				}
				_ = json.Unmarshal(p1, &pr)
				_, h1, _, _, _ := doReq(client, "GET", fmt.Sprintf("%s/api/v1/sync/pull?since=%d", baseURL, pr.ServerTime), tok, "dev-a", "", nil, false)
				etag := h1.Get("ETag")
				if etag == "" {
					return false, "no ETag header"
				}
				c304, h304, b304, _, err := doReq(client, "GET", fmt.Sprintf("%s/api/v1/sync/pull?since=%d", baseURL, pr.ServerTime), tok, "dev-a", etag, nil, false)
				if err != nil || c304 != 304 || len(b304) != 0 || h304.Get("Content-Encoding") != "" {
					return false, fmt.Sprintf("c=%d body=%d ce=%q err=%v", c304, len(b304), h304.Get("Content-Encoding"), err)
				}
				// Mutate a doc -> ETag must invalidate and return 200 with the new doc
				rawNew, _ := json.Marshal(map[string]any{"documents": []syncDoc{{ID: fmt.Sprintf("etag-doc-%d", iter), SpaceID: "s1", Title: "ETag", PayloadJSON: "{}"}}})
				_, _, _, _, _ = doReq(client, "POST", baseURL+"/api/v1/sync/push", tok, "dev-b", "", rawNew, false)
				c200, _, b200, _, _ := doReq(client, "GET", fmt.Sprintf("%s/api/v1/sync/pull?since=%d", baseURL, pr.ServerTime), tok, "dev-a", etag, nil, false)
				ok := c200 == 200 && strings.Contains(string(b200), fmt.Sprintf("etag-doc-%d", iter))
				return ok, fmt.Sprintf("304=ok afterWriteStatus=%d", c200)
			},
		},
		{
			name: "9. SSE delivery & origin device self-echo suppression",
			fn: func(iter int) (bool, string) {
				openSSE := func(devID string) (*http.Response, chan string, error) {
					req, _ := http.NewRequest("GET", baseURL+"/api/v1/sync/events", nil)
					req.Header.Set("Authorization", "Bearer "+tok)
					req.Header.Set("X-Rowe-Device-Id", devID)
					req.Header.Set("Accept", "text/event-stream")
					resp, err := (&http.Client{Timeout: 0}).Do(req)
					if err != nil {
						return nil, nil, err
					}
					ch := make(chan string, 16)
					go func() {
						sc := bufio.NewScanner(resp.Body)
						for sc.Scan() {
							line := sc.Text()
							if strings.HasPrefix(line, "data:") {
								ch <- strings.TrimSpace(strings.TrimPrefix(line, "data:"))
							}
						}
					}()
					return resp, ch, nil
				}
				rOrigin, chOrigin, err := openSSE("dev-sse-origin")
				if err != nil {
					return false, err.Error()
				}
				defer rOrigin.Body.Close()
				rPeer, chPeer, err := openSSE("dev-sse-peer")
				if err != nil {
					return false, err.Error()
				}
				defer rPeer.Body.Close()
				time.Sleep(30 * time.Millisecond)

				id := fmt.Sprintf("sse-doc-%d", iter)
				raw, _ := json.Marshal(map[string]any{"documents": []syncDoc{{ID: id, SpaceID: "s1", Title: "SSE", PayloadJSON: "{}"}}})
				_, _, _, _, _ = doReq(client, "POST", baseURL+"/api/v1/sync/push", tok, "dev-sse-origin", "", raw, false)

				gotPeer := false
				select {
				case msg := <-chPeer:
					gotPeer = strings.Contains(msg, id)
				case <-time.After(1 * time.Second):
				}
				gotOrigin := false
				select {
				case <-chOrigin:
					gotOrigin = true
				case <-time.After(80 * time.Millisecond):
				}
				return gotPeer && !gotOrigin, fmt.Sprintf("peer=%v originEcho=%v", gotPeer, gotOrigin)
			},
		},
		{
			name: "10. Pull snapshot consistency (no lost writes across serverTime)",
			fn: func(iter int) (bool, string) {
				_, _, p0, _, _ := doReq(client, "GET", baseURL+"/api/v1/sync/pull?since=0", tok, "dev-snap", "", nil, false)
				var pr0 struct {
					ServerTime int64 `json:"serverTime"`
				}
				_ = json.Unmarshal(p0, &pr0)
				startWM := pr0.ServerTime

				const writers = 4
				const writesPer = 10
				expectedIDs := make(map[string]bool)
				var mu sync.Mutex
				var wg sync.WaitGroup
				for w := 0; w < writers; w++ {
					wg.Add(1)
					go func(wi int) {
						defer wg.Done()
						for k := 0; k < writesPer; k++ {
							id := fmt.Sprintf("snap-%d-%d-%d", iter, wi, k)
							raw, _ := json.Marshal(map[string]any{"documents": []syncDoc{{ID: id, SpaceID: "s1", Title: id, PayloadJSON: "{}"}}})
							_, _, _, _, _ = doReq(client, "POST", baseURL+"/api/v1/sync/push", tok, fmt.Sprintf("dev-w-%d", wi), "", raw, false)
							mu.Lock()
							expectedIDs[id] = true
							mu.Unlock()
						}
					}(w)
				}
				// Concurrent puller advancing watermark strictly by pull.serverTime (0 overlap!)
				seen := make(map[string]bool)
				doneWriting := make(chan struct{})
				go func() {
					wg.Wait()
					close(doneWriting)
				}()
				wm := startWM
				for {
					_, _, pb, _, _ := doReq(client, "GET", fmt.Sprintf("%s/api/v1/sync/pull?since=%d", baseURL, wm), tok, "dev-puller", "", nil, false)
					var pr struct {
						ServerTime int64     `json:"serverTime"`
						Documents  []syncDoc `json:"documents"`
					}
					_ = json.Unmarshal(pb, &pr)
					for _, d := range pr.Documents {
						seen[d.ID] = true
					}
					if pr.ServerTime > wm {
						wm = pr.ServerTime
					}
					select {
					case <-doneWriting:
						// One final catch-up pull from exact wm (0ms overlap!)
						_, _, pb2, _, _ := doReq(client, "GET", fmt.Sprintf("%s/api/v1/sync/pull?since=%d", baseURL, wm), tok, "dev-puller", "", nil, false)
						var pr2 struct {
							Documents []syncDoc `json:"documents"`
						}
						_ = json.Unmarshal(pb2, &pr2)
						for _, d := range pr2.Documents {
							seen[d.ID] = true
						}
						missing := 0
						for id := range expectedIDs {
							if !seen[id] {
								missing++
							}
						}
						return missing == 0, fmt.Sprintf("missing=%d/%d", missing, len(expectedIDs))
					default:
						time.Sleep(1 * time.Millisecond)
					}
				}
			},
		},
	}

	passCount := 0
	var lines []string
	for _, inv := range invariants {
		allOK := true
		lastNote := ""
		for r := 0; r < repeats; r++ {
			ok, note := inv.fn(r)
			lastNote = note
			if !ok {
				allOK = false
				break
			}
		}
		if allOK {
			passCount++
			lines = append(lines, fmt.Sprintf("  PASS  %s (%s)", inv.name, lastNote))
		} else {
			lines = append(lines, fmt.Sprintf("  FAIL  %s (%s)", inv.name, lastNote))
		}
	}
	return passCount, len(invariants), lines
}

func main() {
	binPath := flag.String("bin", "", "path to compiled rowe-server binary")
	baselineFile := flag.String("baseline", "", "path to baseline.sha256")
	writeBaseline := flag.Bool("write-baseline", false, "write baseline hash instead of checking")
	repeats := flag.Int("repeats", 3, "repeats per reliability invariant")
	flag.Parse()

	if *binPath == "" {
		panic("--bin is required")
	}

	tmpDir, err := os.MkdirTemp("", "rowe-bench-*")
	if err != nil {
		panic(err)
	}
	defer os.RemoveAll(tmpDir)

	dbPath := filepath.Join(tmpDir, "bench.db")
	baseURL, cleanup := startServer(*binPath, dbPath)
	defer cleanup()

	client := &http.Client{
		Timeout: 30 * time.Second,
		Transport: &http.Transport{
			DisableCompression:  true,
			MaxIdleConns:        64,
			MaxIdleConnsPerHost: 64,
		},
	}

	regRaw, _ := json.Marshal(map[string]any{
		"email": "cafkeemail@gmail.com", "password": "BenchPassword12345!", "displayName": "Bench User", "device": "BenchRunner",
	})
	code, _, body, _, err := doReq(client, "POST", baseURL+"/api/v1/auth/register", "", "dev-seed", "", regRaw, false)
	if err != nil || code != 201 {
		panic(fmt.Sprintf("register failed: %d %v %s", code, err, string(body)))
	}
	var authResp struct {
		AccessToken string `json:"accessToken"`
	}
	_ = json.Unmarshal(body, &authResp)
	token := authResp.AccessToken

	// Upload realistic 200KB JPEG user avatar
	avatarRaw := make([]byte, 150_000)
	avatarRaw[0], avatarRaw[1], avatarRaw[2], avatarRaw[3] = 0xFF, 0xD8, 0xFF, 0xE0
	for i := 4; i < len(avatarRaw); i++ {
		avatarRaw[i] = byte((i * 19) & 0xff)
	}
	avBody, _ := json.Marshal(map[string]any{"avatarBase64": base64.StdEncoding.EncodeToString(avatarRaw)})
	cAv, _, _, _, _ := doReq(client, "PUT", baseURL+"/api/v1/auth/avatar", token, "dev-seed", "", avBody, false)
	if cAv != 200 {
		panic(fmt.Sprintf("avatar upload failed: %d", cAv))
	}

	docs := buildWorkspaceDocs()
	for i := 0; i < len(docs); i += 50 {
		end := i + 50
		if end > len(docs) {
			end = len(docs)
		}
		raw, _ := json.Marshal(map[string]any{"documents": docs[i:end]})
		c, _, b, _, e := doReq(client, "POST", baseURL+"/api/v1/sync/push", token, "dev-seed", "", raw, true)
		if e != nil || c != 200 {
			panic(fmt.Sprintf("seed batch failed: %d %v %s", c, e, string(b)))
		}
	}

	// 2 warmup runs
	_, _, _, _ = runBenchmarkCycle(client, baseURL, token, docs)
	_, _, _, _ = runBenchmarkCycle(client, baseURL, token, docs)

	const runs = 7
	durations := make([]time.Duration, 0, runs)
	var lastBreakdown map[string]time.Duration
	var lastWire int64
	var lastHash string
	for i := 0; i < runs; i++ {
		d, bd, w, h := runBenchmarkCycle(client, baseURL, token, docs)
		durations = append(durations, d)
		lastBreakdown = bd
		lastWire = w
		lastHash = h
	}
	sort.Slice(durations, func(i, j int) bool { return durations[i] < durations[j] })
	median := durations[runs/2]
	q1 := durations[runs/4]
	q3 := durations[3*runs/4]
	iqrPct := float64(q3-q1) / float64(median) * 100.0

	eqPass := true
	if *writeBaseline && *baselineFile != "" {
		if err := os.WriteFile(*baselineFile, []byte(lastHash+"\n"), 0o644); err != nil {
			panic(err)
		}
	} else if *baselineFile != "" {
		wantBytes, err := os.ReadFile(*baselineFile)
		if err != nil {
			panic(err)
		}
		want := strings.TrimSpace(string(wantBytes))
		if lastHash != want {
			fmt.Fprintf(os.Stderr, "EQUIVALENCE MISMATCH: got %s want %s\n", lastHash, want)
			eqPass = false
		}
	}

	if err := runHeldOutWorkload(*binPath); err != nil {
		fmt.Fprintf(os.Stderr, "HELD-OUT FAILED: %v\n", err)
		eqPass = false
	}

	passed, total, details := runReliabilityInvariants(*binPath, *repeats)

	fmt.Printf("breakdown: full_pull=%dms batch_push_30x5=%dms delta_pull_100x=%dms single_doc_100x=%dms concurrent_6x25=%dms iqr=%.1f%%\n",
		lastBreakdown["full_pull"].Milliseconds(),
		lastBreakdown["batch_push_30x5"].Milliseconds(),
		lastBreakdown["delta_pull_100x"].Milliseconds(),
		lastBreakdown["single_doc_100x"].Milliseconds(),
		lastBreakdown["concurrent_6x25"].Milliseconds(),
		iqrPct,
	)
	for _, line := range details {
		fmt.Println(line)
	}

	eqStr := "PASS"
	if !eqPass {
		eqStr = "FAIL"
	}
	fmt.Printf("metric=%dms wire=%dB invariants=%d/%d equivalence=%s\n",
		median.Milliseconds(), lastWire, passed, total, eqStr)
	if !eqPass {
		os.Exit(1)
	}
}
