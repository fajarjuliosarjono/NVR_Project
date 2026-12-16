package main

import (
	"encoding/json"
	"net/http"
	"os"
	"strings"
	"sync"
	"syscall"
	"time"
)

// Statistik upload (di memori, direset saat recorder restart) dan kuota akun dari `rclone about`.

type sample struct {
	bytes int64
	dur   time.Duration
}

type uploadStats struct {
	mu          sync.Mutex
	ok, fail    int64
	bytes       int64
	lastOK      time.Time
	lastErr     string
	lastErrAt   time.Time
	current     string
	currentSize int64
	since       time.Time
	recent      []sample // maksimal 30 transfer terakhir
}

func (u *uploadStats) begin(name string, size int64) {
	u.mu.Lock()
	u.current, u.currentSize, u.since = name, size, time.Now()
	u.mu.Unlock()
}

func (u *uploadStats) end(size int64, err error, msg string) {
	u.mu.Lock()
	defer u.mu.Unlock()
	d := time.Since(u.since)
	u.current = ""
	if err != nil {
		u.fail++
		u.lastErr, u.lastErrAt = msg, time.Now()
		return
	}
	u.ok++
	u.bytes += size
	u.lastOK = time.Now()
	u.recent = append(u.recent, sample{size, d})
	if len(u.recent) > 30 {
		u.recent = u.recent[1:]
	}
}

// speedBps: kecepatan upload rata-rata dari transfer terakhir (byte/detik), 0 jika belum ada data.
func (u *uploadStats) speedBps() float64 {
	var b int64
	var d time.Duration
	for _, s := range u.recent {
		if s.bytes < 512*1024 { // file kecil didominasi overhead, abaikan
			continue
		}
		b += s.bytes
		d += s.dur
	}
	if d <= 0 {
		return 0
	}
	return float64(b) / d.Seconds()
}

type aboutCache struct {
	mu         sync.Mutex
	at         time.Time
	data       map[string]int64
	err        string
	refreshing bool
}

func (a *App) refreshAbout() {
	c := &a.about
	c.mu.Lock()
	if c.refreshing || (!c.at.IsZero() && time.Since(c.at) < 10*time.Minute) {
		c.mu.Unlock()
		return
	}
	c.refreshing = true
	c.mu.Unlock()

	go func() {
		name, _, _ := strings.Cut(a.cfg.Remote, ":")
		out, err := a.rclone(a.rootCtx, 60*time.Second, "about", name+":", "--json")
		c.mu.Lock()
		defer c.mu.Unlock()
		c.refreshing = false
		c.at = time.Now()
		if err != nil {
			c.err = strings.TrimSpace(string(out))
			if c.err == "" {
				c.err = err.Error()
			}
			return
		}
		m := map[string]int64{}
		if json.Unmarshal(out, &m) != nil {
			c.err = "format keluaran rclone about tidak dikenal"
			return
		}
		c.data, c.err = m, ""
	}()
}

type camStat struct {
	CameraID     int64 `json:"camera_id"`
	DriveFiles   int64 `json:"drive_files"`
	DriveBytes   int64 `json:"drive_bytes"`
	LocalFiles   int64 `json:"local_files"`
	LocalBytes   int64 `json:"local_bytes"`
	PendingFiles int64 `json:"pending_files"`
	PendingBytes int64 `json:"pending_bytes"`
	LastUploadAt int64 `json:"-"`
}

func (a *App) statusHandler(w http.ResponseWriter, r *http.Request) {
	now := time.Now()
	var st struct {
		Now    int64 `json:"now"`
		Config struct {
			Remote             string  `json:"remote"`
			Enabled            bool    `json:"enabled"`
			BufferHours        int     `json:"buffer_hours"`
			MaxLocalGB         float64 `json:"max_local_gb"`
			RetentionDays      int     `json:"retention_days"`
			DriveRetentionDays int     `json:"drive_retention_days"`
		} `json:"config"`
		Drive struct {
			Files      int64            `json:"files"`
			Bytes      int64            `json:"bytes"`
			Oldest     int64            `json:"oldest"`
			Newest     int64            `json:"newest"`
			Account    map[string]int64 `json:"account"`
			AccountErr string           `json:"account_error"`
			AccountAt  int64            `json:"account_at"`
			GrowthDay  int64            `json:"growth_bytes_per_day"`
			Growth24h  int64            `json:"growth_bytes_24h"`
		} `json:"drive"`
		Queue struct {
			Files       int64   `json:"files"`
			Bytes       int64   `json:"bytes"`
			OldestStart int64   `json:"oldest_start"`
			Current     string  `json:"current"`
			CurrentSize int64   `json:"current_size"`
			CurrentSec  float64 `json:"current_seconds"`
			SpeedBps    float64 `json:"speed_bytes_per_sec"`
			EtaSeconds  float64 `json:"eta_seconds"`
			OK          int64   `json:"ok"`
			Fail        int64   `json:"fail"`
			UploadedB   int64   `json:"uploaded_bytes"`
			LastOK      int64   `json:"last_ok"`
			LastErr     string  `json:"last_error"`
			LastErrAt   int64   `json:"last_error_at"`
		} `json:"queue"`
		Local struct {
			Files     int64  `json:"files"`
			Bytes     int64  `json:"bytes"`
			DiskTotal int64  `json:"disk_total"`
			DiskFree  int64  `json:"disk_free"`
			DiskErr   string `json:"disk_error"`
		} `json:"local"`
		Cameras []camStat `json:"cameras"`
	}
	st.Now = now.Unix()
	st.Config.Remote, st.Config.Enabled = a.cfg.Remote, a.remoteEnabled()
	st.Config.BufferHours, st.Config.MaxLocalGB = a.cfg.BufferHours, a.cfg.MaxGB
	st.Config.RetentionDays, st.Config.DriveRetentionDays = a.cfg.RetentionDays, a.cfg.DriveRetentionDays

	a.db.QueryRow(`SELECT COUNT(*),COALESCE(SUM(size),0),COALESCE(MIN(start),0),COALESCE(MAX(start),0) FROM recordings WHERE uploaded=1`).
		Scan(&st.Drive.Files, &st.Drive.Bytes, &st.Drive.Oldest, &st.Drive.Newest)
	a.db.QueryRow(`SELECT COUNT(*),COALESCE(SUM(size),0) FROM recordings WHERE local=1`).Scan(&st.Local.Files, &st.Local.Bytes)
	a.db.QueryRow(`SELECT COUNT(*),COALESCE(SUM(size),0),COALESCE(MIN(start),0) FROM recordings WHERE uploaded=0 AND local=1`).
		Scan(&st.Queue.Files, &st.Queue.Bytes, &st.Queue.OldestStart)
	a.db.QueryRow(`SELECT COALESCE(SUM(size),0) FROM recordings WHERE start>=?`, now.Add(-24*time.Hour).Unix()).Scan(&st.Drive.Growth24h)
	var week int64
	a.db.QueryRow(`SELECT COALESCE(SUM(size),0) FROM recordings WHERE start>=?`, now.Add(-7*24*time.Hour).Unix()).Scan(&week)
	st.Drive.GrowthDay = week / 7
	if st.Drive.GrowthDay < st.Drive.Growth24h && st.Drive.Oldest > now.Add(-7*24*time.Hour).Unix() {
		st.Drive.GrowthDay = st.Drive.Growth24h // data belum genap 7 hari
	}

	rows, err := a.db.Query(`SELECT camera_id,
COALESCE(SUM(uploaded=1),0), COALESCE(SUM(CASE WHEN uploaded=1 THEN size END),0),
COALESCE(SUM(local=1),0), COALESCE(SUM(CASE WHEN local=1 THEN size END),0),
COALESCE(SUM(uploaded=0 AND local=1),0), COALESCE(SUM(CASE WHEN uploaded=0 AND local=1 THEN size END),0)
FROM recordings GROUP BY camera_id ORDER BY camera_id`)
	st.Cameras = []camStat{}
	if err == nil {
		for rows.Next() {
			var c camStat
			rows.Scan(&c.CameraID, &c.DriveFiles, &c.DriveBytes, &c.LocalFiles, &c.LocalBytes, &c.PendingFiles, &c.PendingBytes)
			st.Cameras = append(st.Cameras, c)
		}
		rows.Close()
	}

	var fs syscall.Statfs_t
	if err := syscall.Statfs(a.cfg.DataDir, &fs); err != nil {
		st.Local.DiskErr = err.Error()
	} else {
		st.Local.DiskTotal = int64(fs.Blocks) * int64(fs.Bsize)
		st.Local.DiskFree = int64(fs.Bavail) * int64(fs.Bsize)
	}
	if _, err := os.Stat(a.cfg.DataDir); err != nil {
		st.Local.DiskErr = err.Error()
	}

	u := &a.up
	u.mu.Lock()
	st.Queue.Current, st.Queue.CurrentSize = u.current, u.currentSize
	if u.current != "" {
		st.Queue.CurrentSec = time.Since(u.since).Seconds()
	}
	st.Queue.SpeedBps = u.speedBps()
	st.Queue.OK, st.Queue.Fail, st.Queue.UploadedB = u.ok, u.fail, u.bytes
	if !u.lastOK.IsZero() {
		st.Queue.LastOK = u.lastOK.Unix()
	}
	st.Queue.LastErr = u.lastErr
	if !u.lastErrAt.IsZero() {
		st.Queue.LastErrAt = u.lastErrAt.Unix()
	}
	u.mu.Unlock()
	if st.Queue.SpeedBps > 0 && st.Queue.Bytes > 0 {
		// Antrean berkurang sebesar (kecepatan upload - laju rekaman baru).
		net := st.Queue.SpeedBps - float64(st.Drive.GrowthDay)/86400
		if net > 0 {
			st.Queue.EtaSeconds = float64(st.Queue.Bytes) / net
		} else {
			st.Queue.EtaSeconds = -1 // antrean tidak akan habis
		}
	}

	if a.remoteEnabled() {
		a.refreshAbout()
		a.about.mu.Lock()
		st.Drive.Account, st.Drive.AccountErr = a.about.data, a.about.err
		if !a.about.at.IsZero() {
			st.Drive.AccountAt = a.about.at.Unix()
		}
		a.about.mu.Unlock()
	}

	w.Header().Set("Cache-Control", "no-store")
	writeJSON(w, http.StatusOK, st)
}
