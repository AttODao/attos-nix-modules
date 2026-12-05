package main

import (
	"errors"
	"fmt"
	"io/fs"
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
	"syscall"
	"time"
)

// Remote copies are unpacked into ~/<remoteDir>/<client host>/<path> and
// replaced on every run (rm -rf, mkdir, tar). tar restores the mtime of the
// copied directory from the client, so the last use is the directory's ctime.

// pruneTmpPrefix names copies a prune has moved aside but not finished
// deleting; they are removed on the next prune whatever their age.
const pruneTmpPrefix = ".heavy-prune-"

// Replaceable in tests.
var (
	pruneNow   = time.Now
	pruneCtime = func(fi os.FileInfo) time.Time {
		if st, ok := fi.Sys().(*syscall.Stat_t); ok {
			return time.Unix(st.Ctim.Sec, st.Ctim.Nsec)
		}
		return fi.ModTime()
	}
)

type pruneOptions struct {
	days   int
	dryRun bool
}

func parsePrune(c config, args []string) (pruneOptions, error) {
	o := pruneOptions{days: c.PruneAfterDays}
	for i := 0; i < len(args); i++ {
		switch a := args[i]; a {
		case "-n", "--dry-run":
			o.dryRun = true
		case "--days":
			if i+1 >= len(args) {
				return o, errors.New("--days needs a value")
			}
			i++
			d, err := strconv.Atoi(args[i])
			if err != nil || d < 1 {
				return o, fmt.Errorf("--days needs a whole number of days >= 1, got %q", args[i])
			}
			o.days = d
		default:
			return o, fmt.Errorf("unknown option %q", a)
		}
	}
	return o, nil
}

type pruneEntry struct {
	path  string
	ctime time.Time
	size  int64
	ino   uint64
}

// activeDir returns the working directory of the job holding this host's
// lock ("" when no job runs). ok is false when the lock is held but its
// owner is not recorded (yet), so the running job's directory is unknown.
func activeDir(c config) (dir string, ok bool) {
	s := localStatus(c)
	if !s.Busy {
		return "", true
	}
	if s.Owner != nil && s.Owner.Cwd != "" {
		return s.Owner.Cwd, true
	}
	return "", false
}

// within reports whether p is dir or below it.
func within(p, dir string) bool {
	if p == "" {
		return false
	}
	p, dir = filepath.Clean(p), filepath.Clean(dir)
	return p == dir || strings.HasPrefix(p, dir+string(filepath.Separator))
}

// isActive reports whether the running job uses the copy at path. The job's
// cwd comes from os.Getwd on the same host, so compare both the literal and
// the symlink-resolved path (home may be a symlink).
func isActive(path, active string) bool {
	if active == "" {
		return false
	}
	if within(active, path) {
		return true
	}
	if resolved, err := filepath.EvalSymlinks(path); err == nil && within(active, resolved) {
		return true
	}
	return false
}

// diskUsage sums the allocated size below path without following symlinks.
func diskUsage(path string) int64 {
	var total int64
	filepath.WalkDir(path, func(_ string, d fs.DirEntry, err error) error {
		if err != nil {
			return nil
		}
		if fi, err := d.Info(); err == nil {
			if st, ok := fi.Sys().(*syscall.Stat_t); ok {
				total += st.Blocks * 512
			} else {
				total += fi.Size()
			}
		}
		return nil
	})
	return total
}

// removeTree deletes path. Copies hold read-only directories (Nix and Go
// caches), so every real directory is made writable first; symlinks are
// removed, never followed.
func removeTree(path string) error {
	filepath.WalkDir(path, func(p string, d fs.DirEntry, err error) error {
		if err == nil && d.IsDir() && d.Type()&fs.ModeSymlink == 0 {
			if fi, err := d.Info(); err == nil && fi.Mode().Perm()&0o700 != 0o700 {
				os.Chmod(p, fi.Mode().Perm()|0o700)
			}
		}
		return nil
	})
	return os.RemoveAll(path)
}

func inode(fi os.FileInfo) uint64 {
	if st, ok := fi.Sys().(*syscall.Stat_t); ok {
		return st.Ino
	}
	return 0
}

// pruneCandidates lists ~/<remoteDir>/*/* copies older than cutoff, plus
// leftovers of an interrupted prune. Only real directories count: a symlink
// at any level is skipped, so nothing outside base is ever touched.
func pruneCandidates(base string, cutoff time.Time, active string) (old []pruneEntry, kept int, err error) {
	bi, err := os.Lstat(base)
	if errors.Is(err, os.ErrNotExist) {
		return nil, 0, nil
	}
	if err != nil {
		return nil, 0, err
	}
	if !bi.IsDir() {
		return nil, 0, fmt.Errorf("%s is not a directory (symlinks are not followed)", base)
	}
	hosts, err := os.ReadDir(base)
	if err != nil {
		return nil, 0, err
	}
	for _, h := range hosts {
		if !h.IsDir() || h.Type()&fs.ModeSymlink != 0 {
			continue
		}
		hostDir := filepath.Join(base, h.Name())
		copies, err := os.ReadDir(hostDir)
		if err != nil {
			logf("warning: %v", err)
			continue
		}
		for _, e := range copies {
			if !e.IsDir() || e.Type()&fs.ModeSymlink != 0 {
				continue
			}
			p := filepath.Join(hostDir, e.Name())
			fi, err := os.Lstat(p)
			if err != nil || !fi.IsDir() {
				continue
			}
			ct := pruneCtime(fi)
			leftover := strings.HasPrefix(e.Name(), pruneTmpPrefix)
			if !leftover && (!ct.Before(cutoff) || isActive(p, active)) {
				kept++
				continue
			}
			old = append(old, pruneEntry{path: p, ctime: ct, ino: inode(fi)})
		}
	}
	sort.Slice(old, func(i, j int) bool { return old[i].path < old[j].path })
	return old, kept, nil
}

// removeCopy moves one copy aside and deletes it. The rename makes a new
// heavy run for the same directory (rm -rf, mkdir, tar) independent of the
// deletion; if the directory was replaced since it was listed, it is kept.
func removeCopy(e pruneEntry) error {
	if strings.HasPrefix(filepath.Base(e.path), pruneTmpPrefix) {
		return removeTree(e.path)
	}
	tmp := filepath.Join(filepath.Dir(e.path), fmt.Sprintf("%s%d-%s", pruneTmpPrefix, os.Getpid(), filepath.Base(e.path)))
	if err := os.Rename(e.path, tmp); err != nil {
		return err
	}
	fi, err := os.Lstat(tmp)
	if err != nil {
		return err
	}
	if e.ino != 0 && inode(fi) != e.ino {
		// Replaced by a new run in the meantime: put it back.
		if err := os.Rename(tmp, e.path); err != nil {
			return fmt.Errorf("replaced while pruning, left at %s: %w", tmp, err)
		}
		return errors.New("replaced by a new run, kept")
	}
	return removeTree(tmp)
}

func humanBytes(b int64) string {
	switch {
	case b >= 1<<30:
		return fmt.Sprintf("%.1fGiB", float64(b)/(1<<30))
	case b >= 1<<20:
		return fmt.Sprintf("%.1fMiB", float64(b)/(1<<20))
	default:
		return fmt.Sprintf("%.1fKiB", float64(b)/(1<<10))
	}
}

// prune removes old copies below base and returns the exit code.
func prune(c config, base string, o pruneOptions) int {
	if o.days < 1 {
		fmt.Println("heavy prune: disabled (pruneAfterDays is 0); pass --days N to prune anyway")
		return 0
	}
	now := pruneNow()
	cutoff := now.Add(-time.Duration(o.days) * 24 * time.Hour)
	active, known := activeDir(c)
	if !known {
		logf("a job holds the lock but its owner is not recorded; not pruning now")
		return exitBusy
	}
	old, kept, err := pruneCandidates(base, cutoff, active)
	if err != nil {
		logf("%v", err)
		return 1
	}
	verb := "removed"
	if o.dryRun {
		verb = "would remove"
	}
	var freed int64
	failed := 0
	for _, e := range old {
		e.size = diskUsage(e.path)
		age := fmt.Sprintf("%dd", int(now.Sub(e.ctime).Hours()/24))
		if !o.dryRun {
			if err := removeCopy(e); err != nil {
				logf("%s: %v", e.path, err)
				failed++
				continue
			}
		}
		freed += e.size
		fmt.Printf("%s %s (%s, last used %s ago)\n", verb, e.path, humanBytes(e.size), age)
	}
	if !o.dryRun {
		// Drop host directories that are now empty.
		if hosts, err := os.ReadDir(base); err == nil {
			for _, h := range hosts {
				if h.IsDir() && h.Type()&fs.ModeSymlink == 0 {
					os.Remove(filepath.Join(base, h.Name())) // fails unless empty
				}
			}
		}
	}
	fmt.Printf("heavy prune: %s %d copies older than %d days in %s, %s; kept %d\n",
		verb, len(old)-failed, o.days, base, humanBytes(freed), kept)
	if failed > 0 {
		return 1
	}
	return 0
}

func cmdPrune(c config, args []string) int {
	o, err := parsePrune(c, args)
	if err != nil {
		logf("%v (usage: heavy prune [--days N] [-n])", err)
		return exitUsage
	}
	home, err := os.UserHomeDir()
	if err != nil {
		logf("%v", err)
		return 1
	}
	if filepath.IsAbs(c.RemoteDir) || c.RemoteDir == "" || strings.Contains(c.RemoteDir, "..") {
		logf("remoteDir %q must be a relative path below the home directory", c.RemoteDir)
		return exitUsage
	}
	return prune(c, filepath.Join(home, c.RemoteDir), o)
}
