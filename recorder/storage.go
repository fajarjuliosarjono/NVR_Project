package main

import (
	"bufio"
	"bytes"
	"context"
	"database/sql"
	"errors"
	"fmt"
	"log"
	"os"
	"os/exec"
	"path"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"time"
)

// Alur: rekam ke disk lokal (buffer) -> unggah segmen selesai ke remote (rclone)
// -> hapus salinan lokal setelah melewati BufferHours atau saat melebihi MaxGB.

func (a *App) remoteEnabled() bool { return a.cfg.Remote != "" }

func (a *App) remotePath(camID int64, file string) string {
	return a.cfg.Remote + "/" + strconv.FormatInt(camID, 10) + "/" + filepath.Base(file)
}

func (a *App) rclone(ctx context.Context, timeout time.Duration, args ...string) ([]byte, error) {
	ctx, cancel := context.WithTimeout(ctx, timeout)
	defer cancel()
	return exec.CommandContext(ctx, a.cfg.Rclone, args...).CombinedOutput()
}

type recRow struct {
	id       int64
	cam      int64
	path     string
	uploaded bool
	local    bool
}

func (a *App) queryRows(query string, args ...any) []recRow {
	rows, err := a.db.Query(query, args...)
	if err != nil {
		log.Printf("query: %v", err)
		return nil
	}
	defer rows.Close()
	var out []recRow
	for rows.Next() {
		var r recRow
		rows.Scan(&r.id, &r.cam, &r.path, &r.uploaded, &r.local)
		out = append(out, r)
	}
	return out
}

const selCols = `SELECT id,camera_id,path,uploaded,local FROM recordings `

// Rekaman terbaru diunggah lebih dulu agar footage terkini cepat aman di remote; antrean lama menyusul.
func (a *App) uploadOnce(ctx context.Context) {
	if !a.remoteEnabled() {
		return
	}
	for _, r := range a.queryRows(selCols + `WHERE uploaded=0 AND local=1 ORDER BY start DESC LIMIT 20`) {
		if ctx.Err() != nil {
			return
		}
		var size int64
		if fi, err := os.Stat(r.path); err == nil {
			size = fi.Size()
		}
		a.up.begin(filepath.Base(r.path), size)
		out, err := a.rclone(ctx, 30*time.Minute, "copyto", r.path, a.remotePath(r.cam, r.path))
		if err != nil {
			msg := strings.TrimSpace(string(out))
			if len(msg) > 300 {
				msg = msg[len(msg)-300:]
			}
			a.up.end(size, err, msg)
			log.Printf("upload %d gagal: %v: %s", r.id, err, msg)
			return // coba lagi di siklus berikutnya
		}
		a.up.end(size, nil, "")
		a.db.Exec(`UPDATE recordings SET uploaded=1 WHERE id=?`, r.id)
	}
}

func (a *App) removeLocal(r recRow) bool {
	if err := os.Remove(r.path); err != nil && !errors.Is(err, os.ErrNotExist) {
		log.Printf("hapus lokal %s: %v", r.path, err)
		return false
	}
	return true
}

func (a *App) retainOnce(ctx context.Context) {
	// 1. Retensi total: hapus lokal + remote + baris DB untuk rekaman yang melewati RETENTION_DAYS.
	// Dengan remote aktif, masa simpan ditentukan DRIVE_RETENTION_DAYS (0 = simpan selamanya).
	// Tanpa remote, RETENTION_DAYS berlaku untuk rekaman lokal.
	days := a.cfg.RetentionDays
	if a.remoteEnabled() {
		days = a.cfg.DriveRetentionDays
	}
	if days > 0 {
		cutoff := time.Now().AddDate(0, 0, -days).Unix()
		for _, r := range a.queryRows(selCols+`WHERE start<?`, cutoff) {
			if r.local && !a.removeLocal(r) {
				continue
			}
			if r.uploaded {
				out, err := a.rclone(ctx, 2*time.Minute, "deletefile", a.remotePath(r.cam, r.path))
				if err != nil && !strings.Contains(string(out), "not found") {
					log.Printf("hapus remote %d: %v", r.id, err)
					continue
				}
			}
			a.db.Exec(`DELETE FROM recordings WHERE id=?`, r.id)
		}
	}

	// 2. Eviksi buffer lokal.
	if a.remoteEnabled() {
		if a.cfg.BufferHours > 0 {
			cutoff := time.Now().Add(-time.Duration(a.cfg.BufferHours) * time.Hour).Unix()
			for _, r := range a.queryRows(selCols+`WHERE uploaded=1 AND local=1 AND start<?`, cutoff) {
				if a.removeLocal(r) {
					a.db.Exec(`UPDATE recordings SET local=0 WHERE id=?`, r.id)
				}
			}
		}
		if a.cfg.MaxGB > 0 {
			limit := int64(a.cfg.MaxGB * 1024 * 1024 * 1024)
			for {
				var total int64
				a.db.QueryRow(`SELECT COALESCE(SUM(size),0) FROM recordings WHERE local=1`).Scan(&total)
				if total <= limit {
					break
				}
				rs := a.queryRows(selCols + `WHERE uploaded=1 AND local=1 ORDER BY start LIMIT 1`)
				if len(rs) == 0 {
					log.Printf("PERINGATAN: buffer lokal melebihi MAX_STORAGE_GB tetapi belum ada segmen yang terunggah")
					break
				}
				if !a.removeLocal(rs[0]) {
					break
				}
				a.db.Exec(`UPDATE recordings SET local=0 WHERE id=?`, rs[0].id)
			}
		}
	} else if a.cfg.MaxGB > 0 {
		// Tanpa remote: hapus rekaman terlama saat melebihi batas.
		limit := int64(a.cfg.MaxGB * 1024 * 1024 * 1024)
		for {
			var total int64
			a.db.QueryRow(`SELECT COALESCE(SUM(size),0) FROM recordings`).Scan(&total)
			if total <= limit {
				break
			}
			rs := a.queryRows(selCols + `ORDER BY start LIMIT 1`)
			if len(rs) == 0 || !a.removeLocal(rs[0]) {
				break
			}
			a.db.Exec(`DELETE FROM recordings WHERE id=?`, rs[0].id)
		}
	}

	a.cleanCache()
}

// Cache unduhan untuk pemutaran rekaman yang sudah tidak ada di lokal.
func (a *App) cacheDir() string { return filepath.Join(a.cfg.DataDir, "cache") }

func (a *App) cleanCache() {
	entries, _ := os.ReadDir(a.cacheDir())
	for _, e := range entries {
		if info, err := e.Info(); err == nil && time.Since(info.ModTime()) > time.Hour {
			os.Remove(filepath.Join(a.cacheDir(), e.Name()))
		}
	}
}

var dlLocks sync.Map // id -> *sync.Mutex

// fileForPlayback mengembalikan path file lokal; mengunduh dari remote jika perlu.
func (a *App) fileForPlayback(ctx context.Context, id int64) (string, error) {
	rs := a.queryRows(selCols+`WHERE id=?`, id)
	if len(rs) == 0 {
		return "", os.ErrNotExist
	}
	r := rs[0]
	if r.local {
		if _, err := os.Stat(r.path); err == nil {
			return r.path, nil
		}
	}
	if !r.uploaded || !a.remoteEnabled() {
		return "", os.ErrNotExist
	}
	dst := filepath.Join(a.cacheDir(), fmt.Sprintf("%d.mp4", id))
	mu, _ := dlLocks.LoadOrStore(id, &sync.Mutex{})
	mu.(*sync.Mutex).Lock()
	defer mu.(*sync.Mutex).Unlock()
	if _, err := os.Stat(dst); err == nil {
		os.Chtimes(dst, time.Now(), time.Now())
		return dst, nil
	}
	if err := os.MkdirAll(a.cacheDir(), 0o755); err != nil {
		return "", err
	}
	tmp := dst + ".part"
	if out, err := a.rclone(ctx, 10*time.Minute, "copyto", a.remotePath(r.cam, r.path), tmp); err != nil {
		os.Remove(tmp)
		return "", fmt.Errorf("unduh remote: %v: %s", err, strings.TrimSpace(string(out)))
	}
	return dst, os.Rename(tmp, dst)
}

// bumpCameraSeq memastikan ID kamera baru tidak bertabrakan dengan ID kamera lama yang
// rekamannya masih ada (mis. setelah database dibuat ulang).
func (a *App) bumpCameraSeq() {
	var maxCam sql.NullInt64
	a.db.QueryRow(`SELECT MAX(camera_id) FROM recordings`).Scan(&maxCam)
	if !maxCam.Valid {
		return
	}
	var seq int64
	err := a.db.QueryRow(`SELECT seq FROM sqlite_sequence WHERE name='cameras'`).Scan(&seq)
	switch {
	case errors.Is(err, sql.ErrNoRows):
		a.db.Exec(`INSERT INTO sqlite_sequence(name,seq) VALUES('cameras',?)`, maxCam.Int64)
	case err == nil && seq < maxCam.Int64:
		a.db.Exec(`UPDATE sqlite_sequence SET seq=? WHERE name='cameras'`, maxCam.Int64)
	}
}

// syncRemote membaca daftar file di remote dan mengisi database dengan rekaman yang belum tercatat,
// sehingga semua rekaman di Drive tampil walaupun database dibuat ulang atau sudah melewati masa simpan.
func (a *App) syncRemote(ctx context.Context) {
	if !a.remoteEnabled() || !a.syncMu.TryLock() {
		return
	}
	defer a.syncMu.Unlock()

	ctx, cancel := context.WithTimeout(ctx, 20*time.Minute)
	defer cancel()
	out, err := exec.CommandContext(ctx, a.cfg.Rclone, "lsf", "-R", "--files-only", "--format", "sp", "--separator", "|", a.cfg.Remote).Output()
	if err != nil {
		log.Printf("sync remote gagal: %v", err)
		return
	}

	type item struct {
		cam   int64
		file  string
		start int64
		size  int64
	}
	var items []item
	sc := bufio.NewScanner(bytes.NewReader(out))
	for sc.Scan() {
		sizeStr, rel, ok := strings.Cut(sc.Text(), "|")
		dir, file := path.Split(rel)
		if !ok || !strings.HasSuffix(file, ".mp4") {
			continue
		}
		cam, err := strconv.ParseInt(strings.Trim(dir, "/"), 10, 64)
		if err != nil {
			continue
		}
		ts, err := time.ParseInLocation("20060102_150405", strings.TrimSuffix(file, ".mp4"), time.Local)
		if err != nil {
			continue
		}
		size, _ := strconv.ParseInt(sizeStr, 10, 64)
		items = append(items, item{cam, file, ts.Unix(), size})
	}

	tx, err := a.db.Begin()
	if err != nil {
		return
	}
	stmt, err := tx.Prepare(`INSERT INTO recordings(camera_id,start,size,path,uploaded,local) VALUES(?,?,?,?,1,0)
ON CONFLICT(path) DO UPDATE SET uploaded=1 WHERE recordings.size=excluded.size`)
	if err != nil {
		tx.Rollback()
		return
	}
	for _, it := range items {
		stmt.Exec(it.cam, it.start, it.size, filepath.Join(a.cfg.DataDir, "recordings", strconv.FormatInt(it.cam, 10), it.file))
	}
	stmt.Close()
	if err := tx.Commit(); err != nil {
		log.Printf("sync remote: commit: %v", err)
		return
	}
	a.bumpCameraSeq()
	log.Printf("sync remote selesai: %d file di remote", len(items))
}

func (a *App) syncLoop(ctx context.Context) {
	t := time.NewTicker(6 * time.Hour)
	defer t.Stop()
	select { // beri waktu service lain siap
	case <-ctx.Done():
		return
	case <-time.After(20 * time.Second):
	}
	for {
		a.syncRemote(ctx)
		select {
		case <-ctx.Done():
			return
		case <-t.C:
		}
	}
}
