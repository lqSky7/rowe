package store

/*
#cgo LDFLAGS: -lsqlite3
#include <sqlite3.h>
#include <stdlib.h>

static int bind_text_transient(sqlite3_stmt *stmt, int idx, const char *val, int len) {
    if (len == 0 || val == NULL) {
        return sqlite3_bind_text(stmt, idx, "", 0, SQLITE_STATIC);
    }
    return sqlite3_bind_text(stmt, idx, val, len, SQLITE_TRANSIENT);
}
*/
import "C"

import (
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"unsafe"
)

const (
	sqliteReadPoolSize    = 4
	maxCachedPreparedStmt = 128
)

// sqliteConn wraps a single libsqlite3 handle with its own prepared-statement cache.
// Callers must guarantee exclusive access to a sqliteConn while in use.
type sqliteConn struct {
	db    *C.sqlite3
	stmts map[string]*C.sqlite3_stmt
}

func openSQLiteConn(path string, readOnly bool) (*sqliteConn, error) {
	cPath := C.CString(path)
	defer C.free(unsafe.Pointer(cPath))

	var handle *C.sqlite3
	var flags C.int
	if readOnly {
		// In WAL mode, readers must be able to map/create the -shm index even on a fresh DB,
		// so open READWRITE|NOMUTEX and enforce strict read-only semantics via PRAGMA query_only=ON.
		flags = C.SQLITE_OPEN_READWRITE | C.SQLITE_OPEN_NOMUTEX
	} else {
		flags = C.SQLITE_OPEN_READWRITE | C.SQLITE_OPEN_CREATE | C.SQLITE_OPEN_FULLMUTEX
	}
	if rc := C.sqlite3_open_v2(cPath, &handle, flags, nil); rc != C.SQLITE_OK {
		msg := C.GoString(C.sqlite3_errmsg(handle))
		if handle != nil {
			C.sqlite3_close(handle)
		}
		return nil, fmt.Errorf("sqlite open: %s", msg)
	}
	return &sqliteConn{
		db:    handle,
		stmts: make(map[string]*C.sqlite3_stmt, 16),
	}, nil
}

func (c *sqliteConn) close() error {
	if c.db == nil {
		return nil
	}
	for k, stmt := range c.stmts {
		C.sqlite3_finalize(stmt)
		delete(c.stmts, k)
	}
	rc := C.sqlite3_close_v2(c.db)
	c.db = nil
	if rc != C.SQLITE_OK {
		return fmt.Errorf("sqlite close failed: code %d", int(rc))
	}
	return nil
}

func isCacheableSQL(query string) bool {
	trimmed := strings.TrimSpace(query)
	if len(trimmed) < 4 {
		return false
	}
	if len(trimmed) >= 6 {
		p6 := strings.ToUpper(trimmed[:6])
		if p6 == "SELECT" || p6 == "INSERT" || p6 == "UPDATE" || p6 == "DELETE" || p6 == "COMMIT" || p6 == "ROLLBA" {
			return true
		}
	}
	if len(trimmed) >= 5 && strings.ToUpper(trimmed[:5]) == "BEGIN" {
		return true
	}
	return strings.ToUpper(trimmed[:4]) == "WITH"
}

func (c *sqliteConn) acquireStmt(query string, args ...any) (*C.sqlite3_stmt, bool, error) {
	if c.db == nil {
		return nil, false, errors.New("database closed")
	}

	var stmt *C.sqlite3_stmt
	cached := false

	if isCacheableSQL(query) {
		if existing, ok := c.stmts[query]; ok {
			stmt = existing
			cached = true
		}
	}

	if stmt == nil {
		cQuery := C.CString(query)
		rc := C.sqlite3_prepare_v2(c.db, cQuery, -1, &stmt, nil)
		C.free(unsafe.Pointer(cQuery))
		if rc != C.SQLITE_OK {
			return nil, false, c.lastErr(rc)
		}
		if isCacheableSQL(query) {
			if len(c.stmts) >= maxCachedPreparedStmt {
				for k, oldStmt := range c.stmts {
					C.sqlite3_finalize(oldStmt)
					delete(c.stmts, k)
					break
				}
			}
			c.stmts[query] = stmt
			cached = true
		}
	}

	for idx, arg := range args {
		pos := C.int(idx + 1)
		var rc C.int
		switch v := arg.(type) {
		case nil:
			rc = C.sqlite3_bind_null(stmt, pos)
		case string:
			if len(v) == 0 {
				rc = C.bind_text_transient(stmt, pos, nil, 0)
			} else {
				rc = C.bind_text_transient(stmt, pos, (*C.char)(unsafe.Pointer(unsafe.StringData(v))), C.int(len(v)))
			}
		case int:
			rc = C.sqlite3_bind_int64(stmt, pos, C.sqlite3_int64(v))
		case int64:
			rc = C.sqlite3_bind_int64(stmt, pos, C.sqlite3_int64(v))
		case float64:
			rc = C.sqlite3_bind_double(stmt, pos, C.double(v))
		case bool:
			if v {
				rc = C.sqlite3_bind_int64(stmt, pos, 1)
			} else {
				rc = C.sqlite3_bind_int64(stmt, pos, 0)
			}
		default:
			c.releaseStmt(stmt, cached)
			return nil, false, fmt.Errorf("unsupported sqlite arg type %T", arg)
		}
		if rc != C.SQLITE_OK {
			c.releaseStmt(stmt, cached)
			return nil, false, c.lastErr(rc)
		}
	}
	return stmt, cached, nil
}

func (c *sqliteConn) releaseStmt(stmt *C.sqlite3_stmt, cached bool) {
	if stmt == nil {
		return
	}
	if cached {
		C.sqlite3_reset(stmt)
		C.sqlite3_clear_bindings(stmt)
	} else {
		C.sqlite3_finalize(stmt)
	}
}

func (c *sqliteConn) exec(query string, args ...any) error {
	stmt, cached, err := c.acquireStmt(query, args...)
	if err != nil {
		return err
	}
	defer c.releaseStmt(stmt, cached)

	rc := C.sqlite3_step(stmt)
	if rc != C.SQLITE_DONE && rc != C.SQLITE_ROW {
		return c.lastErr(rc)
	}
	return nil
}

func (c *sqliteConn) queryRows(query string, args []any, scan func(cols []any) error) error {
	stmt, cached, err := c.acquireStmt(query, args...)
	if err != nil {
		return err
	}
	defer c.releaseStmt(stmt, cached)

	colCount := int(C.sqlite3_column_count(stmt))
	vals := make([]any, colCount)
	for {
		rc := C.sqlite3_step(stmt)
		if rc == C.SQLITE_DONE {
			break
		}
		if rc != C.SQLITE_ROW {
			return c.lastErr(rc)
		}
		for i := 0; i < colCount; i++ {
			switch C.sqlite3_column_type(stmt, C.int(i)) {
			case C.SQLITE_INTEGER:
				vals[i] = int64(C.sqlite3_column_int64(stmt, C.int(i)))
			case C.SQLITE_FLOAT:
				vals[i] = float64(C.sqlite3_column_double(stmt, C.int(i)))
			case C.SQLITE_TEXT:
				ptr := C.sqlite3_column_text(stmt, C.int(i))
				n := C.sqlite3_column_bytes(stmt, C.int(i))
				vals[i] = C.GoStringN((*C.char)(unsafe.Pointer(ptr)), n)
			case C.SQLITE_NULL:
				vals[i] = nil
			default:
				ptr := C.sqlite3_column_text(stmt, C.int(i))
				n := C.sqlite3_column_bytes(stmt, C.int(i))
				vals[i] = C.GoStringN((*C.char)(unsafe.Pointer(ptr)), n)
			}
		}
		if err := scan(vals); err != nil {
			return err
		}
	}
	return nil
}

func (c *sqliteConn) lastErr(rc C.int) error {
	msg := C.GoString(C.sqlite3_errmsg(c.db))
	if rc == C.SQLITE_CONSTRAINT || rc == C.SQLITE_CONSTRAINT_UNIQUE {
		return fmt.Errorf("%w: %s", ErrAlreadyExists, msg)
	}
	return fmt.Errorf("sqlite error (%d): %s", int(rc), msg)
}

// sqliteDB is a zero-dependency CGO wrapper over libsqlite3 with WAL mode,
// prepared-statement caching, zero-copy string bindings, and a concurrent
// read-only connection pool so reads never stall behind write transactions.
type sqliteDB struct {
	mu      sync.Mutex
	writer  *sqliteConn
	readers chan *sqliteConn
	closed  bool
}

func openSQLite(path string) (*sqliteDB, error) {
	if path != ":memory:" {
		if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
			return nil, fmt.Errorf("mkdir db dir: %w", err)
		}
	}

	writer, err := openSQLiteConn(path, false)
	if err != nil {
		return nil, err
	}

	writerPragmas := []string{
		"PRAGMA auto_vacuum=INCREMENTAL;",
		"PRAGMA journal_mode=WAL;",
		"PRAGMA synchronous=NORMAL;",
		"PRAGMA foreign_keys=ON;",
		"PRAGMA busy_timeout=5000;",
		"PRAGMA cache_size=-32768;",
		"PRAGMA temp_store=MEMORY;",
		"PRAGMA mmap_size=268435456;",
		"PRAGMA wal_autocheckpoint=8000;",
		"PRAGMA journal_size_limit=67108864;",
	}
	for _, p := range writerPragmas {
		if err := writer.exec(p); err != nil {
			_ = writer.close()
			return nil, err
		}
	}

	s := &sqliteDB{writer: writer}

	// File-backed WAL databases open a dedicated pool of read-only handles for lock-free concurrent reads.
	if path != ":memory:" {
		pool := make(chan *sqliteConn, sqliteReadPoolSize)
		readerPragmas := []string{
			"PRAGMA query_only=ON;",
			"PRAGMA busy_timeout=5000;",
			"PRAGMA cache_size=-16384;",
			"PRAGMA temp_store=MEMORY;",
			"PRAGMA mmap_size=268435456;",
		}
		for i := 0; i < sqliteReadPoolSize; i++ {
			rc, err := openSQLiteConn(path, true)
			if err != nil {
				close(pool)
				for c := range pool {
					_ = c.close()
				}
				_ = writer.close()
				return nil, err
			}
			for _, p := range readerPragmas {
				if err := rc.exec(p); err != nil {
					_ = rc.close()
					close(pool)
					for c := range pool {
						_ = c.close()
					}
					_ = writer.close()
					return nil, err
				}
			}
			pool <- rc
		}
		s.readers = pool
	}

	return s, nil
}

func (s *sqliteDB) close() error {
	s.mu.Lock()
	if s.closed {
		s.mu.Unlock()
		return nil
	}
	s.closed = true
	pool := s.readers
	s.readers = nil
	writer := s.writer
	s.writer = nil
	s.mu.Unlock()

	var firstErr error
	if pool != nil {
		for i := 0; i < sqliteReadPoolSize; i++ {
			if rc := <-pool; rc != nil {
				if err := rc.close(); err != nil && firstErr == nil {
					firstErr = err
				}
			}
		}
	}
	if writer != nil {
		if err := writer.close(); err != nil && firstErr == nil {
			firstErr = err
		}
	}
	return firstErr
}

func (s *sqliteDB) exec(query string, args ...any) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.execLocked(query, args...)
}

func (s *sqliteDB) execLocked(query string, args ...any) error {
	if s.writer == nil {
		return errors.New("database closed")
	}
	return s.writer.exec(query, args...)
}

// withTx executes fn inside an atomic SQLite transaction (BEGIN IMMEDIATE / COMMIT / ROLLBACK)
// while holding the writer mutex so concurrent writers never interleave statements inside the tx.
func (s *sqliteDB) withTx(fn func() error) error {
	return s.withTxAfterCommit(fn, nil)
}

// withTxAfterCommit runs fn inside an atomic transaction and, if COMMIT succeeds, invokes onCommit
// while still holding the writer mutex so write-through caches stay strictly serialized with commits.
func (s *sqliteDB) withTxAfterCommit(fn func() error, onCommit func()) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.writer == nil {
		return errors.New("database closed")
	}
	if err := s.writer.exec("BEGIN IMMEDIATE;"); err != nil {
		return err
	}
	if err := fn(); err != nil {
		_ = s.writer.exec("ROLLBACK;")
		return err
	}
	if err := s.writer.exec("COMMIT;"); err != nil {
		_ = s.writer.exec("ROLLBACK;")
		return err
	}
	if onCommit != nil {
		onCommit()
	}
	return nil
}

// queryRows runs a read-only SELECT concurrently on the WAL reader pool (falling back to writer for :memory:).
func (s *sqliteDB) queryRows(query string, args []any, scan func(cols []any) error) error {
	if s.readers != nil {
		rc := <-s.readers
		defer func() { s.readers <- rc }()
		return rc.queryRows(query, args, scan)
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.queryRowsLocked(query, args, scan)
}

func (s *sqliteDB) queryRowsLocked(query string, args []any, scan func(cols []any) error) error {
	if s.writer == nil {
		return errors.New("database closed")
	}
	return s.writer.queryRows(query, args, scan)
}

func asString(v any) string {
	if s, ok := v.(string); ok {
		return s
	}
	return ""
}

func asInt64(v any) int64 {
	if n, ok := v.(int64); ok {
		return n
	}
	return 0
}
