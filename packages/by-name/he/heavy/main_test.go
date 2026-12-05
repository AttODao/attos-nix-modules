package main

import (
	"errors"
	"os"
	"path/filepath"
	"strings"
	"syscall"
	"testing"
	"time"
)

func TestShellQuote(t *testing.T) {
	cases := map[string]string{
		"":          "''",
		"a b":       "'a b'",
		"it's":      `'it'\''s'`,
		"$HOME":     "'$HOME'",
		"line\nend": "'line\nend'",
	}
	for in, want := range cases {
		if got := shellQuote(in); got != want {
			t.Errorf("shellQuote(%q) = %q, want %q", in, got, want)
		}
	}
	if got := shellJoin([]string{"nix", "eval", "a b"}); got != "'nix' 'eval' 'a b'" {
		t.Errorf("shellJoin = %q", got)
	}
}

func TestRemoteDirName(t *testing.T) {
	got := remoteDirName(".cache/heavy", "hermes", "/var/lib/hermes/workspace/x/")
	if got != ".cache/heavy/hermes/var_lib_hermes_workspace_x" {
		t.Errorf("got %q", got)
	}
	if got := remoteDirName(".cache/heavy", "h", "/"); got != ".cache/heavy/h/root" {
		t.Errorf("root: got %q", got)
	}
}

func TestLoadConfig(t *testing.T) {
	dir := t.TempDir()
	c, err := loadConfig(filepath.Join(dir, "missing.json"))
	if err != nil || c.MemoryMax != "6G" || len(c.Remotes) != 0 {
		t.Fatalf("missing file: %+v %v", c, err)
	}
	p := filepath.Join(dir, "c.json")
	os.WriteFile(p, []byte(`{"memoryMax":"48G","remotes":[{"name":"attodesk","ssh":"attodesk.example"}]}`), 0o644)
	c, err = loadConfig(p)
	if err != nil || c.MemoryMax != "48G" || c.MemoryHigh != "4G" || c.Remotes[0].SSH != "attodesk.example" {
		t.Fatalf("file: %+v %v", c, err)
	}
	os.WriteFile(p, []byte(`{`), 0o644)
	if _, err := loadConfig(p); err == nil {
		t.Fatal("invalid JSON accepted")
	}
}

func TestSizes(t *testing.T) {
	for _, s := range []string{"512M", "6G", "1024", "infinity"} {
		if !validSize(s) {
			t.Errorf("%q rejected", s)
		}
	}
	for _, s := range []string{"", "6GB", "-1", "1.5G", "inf"} {
		if validSize(s) {
			t.Errorf("%q accepted", s)
		}
	}
	if got := highFromMax("10G"); got != "9126805504" {
		t.Errorf("highFromMax(10G) = %s", got)
	}
}

func TestParseRun(t *testing.T) {
	t.Setenv("HEAVY_HOST", "")
	o, err := parseRun([]string{"--remote", "attodesk", "--env", "A=b c", "--", "nix", "--", "x"})
	if err != nil || o.mode != "remote" || o.remote != "attodesk" || strings.Join(o.command, " ") != "nix -- x" || o.env[0] != "A=b c" {
		t.Fatalf("%+v %v", o, err)
	}
	if _, err := parseRun([]string{"--env", "1A=b", "--", "x"}); err == nil {
		t.Error("bad env name accepted")
	}
	if _, err := parseRun([]string{"--mem-max", "6GB", "--", "x"}); err == nil {
		t.Error("bad size accepted")
	}
	if _, err := parseRun([]string{"--local"}); err == nil {
		t.Error("missing command accepted")
	}
	t.Setenv("HEAVY_HOST", "local")
	if o, _ := parseRun([]string{"--", "x"}); o.mode != "local" {
		t.Errorf("HEAVY_HOST=local: %+v", o)
	}
	if o, _ := parseRun([]string{"--auto", "--", "x"}); o.mode != "auto" {
		t.Errorf("flag over env: %+v", o)
	}
}

func TestLockNoWait(t *testing.T) {
	dir := t.TempDir()
	c := defaultConfig()
	c.LockFile = filepath.Join(dir, "lock")
	c.OwnerFile = filepath.Join(dir, "owner")
	first, code := acquire(c, true)
	if first == nil || code != 0 {
		t.Fatalf("first acquire: %d", code)
	}
	defer first.Close()
	writeOwner(c, []string{"sleep", "1"})
	second, code := acquire(c, true)
	if second != nil || code != exitBusy {
		t.Fatalf("second acquire: %v %d", second, code)
	}
	if s := localStatus(c); !s.Busy || s.Owner == nil || s.Owner.Command != "sleep 1" {
		t.Fatalf("status: %+v", s)
	}
	syscall.Flock(int(first.Fd()), syscall.LOCK_UN)
	if s := localStatus(c); s.Busy {
		t.Fatal("still busy after unlock")
	}
}

func TestPickRemote(t *testing.T) {
	saved := sshProbe
	defer func() { sshProbe = saved }()
	remotes := []remote{{"a", "a.example"}, {"b", "b.example"}}
	sshProbe = func(dest string) error {
		if dest == "b.example" {
			return nil
		}
		return errors.New("unreachable")
	}
	if r := pickRemote(remotes); r == nil || r.Name != "b" {
		t.Fatalf("got %+v", r)
	}
	sshProbe = func(string) error { return errors.New("unreachable") }
	if r := pickRemote(remotes); r != nil {
		t.Fatalf("got %+v", r)
	}
	if r := pickRemote(nil); r != nil {
		t.Fatal("empty remotes")
	}
}

func TestMeminfo(t *testing.T) {
	m := readMeminfo(strings.NewReader("MemTotal:       12000 kB\nMemAvailable:    6000 kB\nHugePages_Total:       0\n"))
	if m["MemTotal"] != 12000*1024 || m["MemAvailable"] != 6000*1024 || m["HugePages_Total"] != 0 {
		t.Fatalf("%v", m)
	}
}

func TestExitCode(t *testing.T) {
	if exitCode(nil) != 0 {
		t.Error("nil")
	}
	if exitCode(errors.New("x")) != 1 {
		t.Error("plain error")
	}
}

func TestIsTerminal(t *testing.T) {
	null, err := os.Open("/dev/null")
	if err != nil {
		t.Skip(err)
	}
	defer null.Close()
	if isTerminal(null) {
		t.Error("/dev/null is a character device but not a terminal")
	}
	f, _ := os.CreateTemp(t.TempDir(), "x")
	defer f.Close()
	if isTerminal(f) {
		t.Error("regular file reported as a terminal")
	}
}

func TestPause(t *testing.T) {
	dir := t.TempDir()
	c := defaultConfig()
	c.LockFile = filepath.Join(dir, "lock")
	c.OwnerFile = filepath.Join(dir, "owner")
	if pausedReason(c) != "" {
		t.Fatal("no pause file configured but paused")
	}
	c.PauseFile = filepath.Join(dir, "paused")
	if pausedReason(c) != "" {
		t.Fatal("missing pause file but paused")
	}
	os.WriteFile(c.PauseFile, nil, 0o644)
	if pausedReason(c) != "paused" {
		t.Fatalf("empty pause file: %q", pausedReason(c))
	}
	os.WriteFile(c.PauseFile, []byte("attos-jobs pause by attodao\n"), 0o644)
	if got := pausedReason(c); got != "attos-jobs pause by attodao" {
		t.Fatalf("reason: %q", got)
	}
	if code := runLocal(c, runOptions{command: []string{"true"}}); code != exitBusy {
		t.Fatalf("paused host ran a job: exit %d", code)
	}
	if s := localStatus(c); s.Paused == "" || !strings.Contains(s.line(), "paused") {
		t.Fatalf("status does not report the pause: %+v", s)
	}
}

// pruneFixture builds base/<host>/<copy> directories and a directory outside
// base that symlinks point to. It returns base and the outside directory.
func pruneFixture(t *testing.T) (string, string) {
	t.Helper()
	root := t.TempDir()
	base := filepath.Join(root, "home", ".cache", "heavy")
	outside := filepath.Join(root, "outside")
	for _, d := range []string{
		filepath.Join(base, "hermes", "old"),
		filepath.Join(base, "hermes", "new"),
		filepath.Join(base, "hermes", "active", "sub"),
		filepath.Join(base, "hermes", "readonly", "cache", "deep"),
		filepath.Join(base, "hermes", pruneTmpPrefix+"1-left"),
		filepath.Join(base, "other", "gone"),
		outside,
	} {
		if err := os.MkdirAll(d, 0o755); err != nil {
			t.Fatal(err)
		}
	}
	os.WriteFile(filepath.Join(base, "hermes", "old", "f"), []byte("data"), 0o644)
	os.WriteFile(filepath.Join(outside, "keep"), []byte("keep"), 0o644)
	// Read-only tree as left by Nix and Go module caches.
	ro := filepath.Join(base, "hermes", "readonly")
	os.WriteFile(filepath.Join(ro, "cache", "deep", "f"), []byte("x"), 0o444)
	os.Chmod(filepath.Join(ro, "cache", "deep"), 0o555)
	os.Chmod(filepath.Join(ro, "cache"), 0o555)
	t.Cleanup(func() {
		filepath.WalkDir(root, func(p string, d os.DirEntry, err error) error {
			if err == nil && d.IsDir() {
				os.Chmod(p, 0o755)
			}
			return nil
		})
	})
	// Symlinks at the copy and the host level, pointing outside base.
	os.Symlink(outside, filepath.Join(base, "hermes", "link"))
	os.Symlink(outside, filepath.Join(base, "hostlink"))
	// A symlink inside an old copy must be removed, not followed.
	os.Symlink(outside, filepath.Join(base, "hermes", "old", "escape"))
	return base, outside
}

// fakeCtimes makes copies named in old 30 days old and everything else new.
func fakeCtimes(t *testing.T, now time.Time, old ...string) {
	t.Helper()
	savedNow, savedCtime := pruneNow, pruneCtime
	t.Cleanup(func() { pruneNow, pruneCtime = savedNow, savedCtime })
	pruneNow = func() time.Time { return now }
	pruneCtime = func(fi os.FileInfo) time.Time {
		for _, n := range old {
			if fi.Name() == n {
				return now.Add(-30 * 24 * time.Hour)
			}
		}
		return now.Add(-time.Hour)
	}
}

func pruneTestConfig(t *testing.T) config {
	dir := t.TempDir()
	c := defaultConfig()
	c.LockFile = filepath.Join(dir, "lock")
	c.OwnerFile = filepath.Join(dir, "owner")
	return c
}

func exists(p string) bool { _, err := os.Lstat(p); return err == nil }

func TestPrune(t *testing.T) {
	base, outside := pruneFixture(t)
	c := pruneTestConfig(t)
	fakeCtimes(t, time.Now(), "old", "readonly", "gone", "active", "link", "hostlink")

	// A running job uses "active": hold the lock with its cwd recorded.
	wd, _ := os.Getwd()
	os.Chdir(filepath.Join(base, "hermes", "active", "sub"))
	lock, code := acquire(c, true)
	if lock == nil {
		t.Fatalf("acquire: %d", code)
	}
	writeOwner(c, []string{"nix", "build"})
	os.Chdir(wd)
	defer lock.Close()

	// Dry run removes nothing.
	if code := prune(c, base, pruneOptions{days: 14, dryRun: true}); code != 0 {
		t.Fatalf("dry run: exit %d", code)
	}
	for _, n := range []string{"old", "readonly", pruneTmpPrefix + "1-left"} {
		if !exists(filepath.Join(base, "hermes", n)) {
			t.Fatalf("dry run removed %s", n)
		}
	}
	old, kept, err := pruneCandidates(base, time.Now().Add(-14*24*time.Hour), filepath.Join(base, "hermes", "active", "sub"))
	if err != nil {
		t.Fatal(err)
	}
	var names []string
	for _, e := range old {
		names = append(names, filepath.Base(filepath.Dir(e.path))+"/"+filepath.Base(e.path))
	}
	if got := strings.Join(names, " "); got != "hermes/"+pruneTmpPrefix+"1-left hermes/old hermes/readonly other/gone" {
		t.Fatalf("candidates: %s", got)
	}
	if kept != 2 { // new, active
		t.Fatalf("kept %d", kept)
	}

	if code := prune(c, base, pruneOptions{days: 14}); code != 0 {
		t.Fatalf("prune: exit %d", code)
	}
	for _, n := range []string{"hermes/old", "hermes/readonly", "hermes/" + pruneTmpPrefix + "1-left", "other"} {
		if exists(filepath.Join(base, n)) {
			t.Errorf("%s not removed", n)
		}
	}
	for _, n := range []string{"hermes/new", "hermes/active/sub", "hermes/link", "hostlink"} {
		if !exists(filepath.Join(base, n)) {
			t.Errorf("%s removed", n)
		}
	}
	if !exists(filepath.Join(outside, "keep")) {
		t.Fatal("followed a symlink out of the base directory")
	}
	entries, _ := os.ReadDir(filepath.Join(base, "hermes"))
	for _, e := range entries {
		if strings.HasPrefix(e.Name(), pruneTmpPrefix) {
			t.Errorf("left %s behind", e.Name())
		}
	}
}

func TestPruneRealCtime(t *testing.T) {
	base, _ := pruneFixture(t)
	c := pruneTestConfig(t)
	saved := pruneNow
	defer func() { pruneNow = saved }()
	// Just created, so every copy is younger than a day.
	if old, _, _ := pruneCandidates(base, time.Now().Add(-24*time.Hour), ""); len(old) != 1 || !strings.HasPrefix(filepath.Base(old[0].path), pruneTmpPrefix) {
		t.Fatalf("fresh copies listed: %+v", old)
	}
	// Twenty days later all of them are old by ctime.
	pruneNow = func() time.Time { return time.Now().Add(20 * 24 * time.Hour) }
	if code := prune(c, base, pruneOptions{days: 14}); code != 0 {
		t.Fatalf("exit %d", code)
	}
	if exists(filepath.Join(base, "hermes", "new")) || exists(filepath.Join(base, "other")) {
		t.Fatal("old copies kept")
	}
	if !exists(filepath.Join(base, "hermes", "link")) {
		t.Fatal("symlink removed")
	}
}

func TestPruneBusyUnknownOwner(t *testing.T) {
	base, _ := pruneFixture(t)
	c := pruneTestConfig(t)
	fakeCtimes(t, time.Now(), "old")
	lock, _ := acquire(c, true)
	defer lock.Close()
	if code := prune(c, base, pruneOptions{days: 14}); code != exitBusy {
		t.Fatalf("exit %d", code)
	}
	if !exists(filepath.Join(base, "hermes", "old")) {
		t.Fatal("pruned while the running job is unknown")
	}
}

func TestPruneReplacedCopy(t *testing.T) {
	base, _ := pruneFixture(t)
	p := filepath.Join(base, "hermes", "old")
	fi, _ := os.Lstat(p)
	// Listed with another inode: a new run replaced the directory since.
	if err := removeCopy(pruneEntry{path: p, ino: inode(fi) + 1}); err == nil {
		t.Fatal("replaced copy removed")
	}
	if !exists(filepath.Join(p, "f")) {
		t.Fatal("replaced copy not put back")
	}
	if err := removeCopy(pruneEntry{path: p, ino: inode(fi)}); err != nil || exists(p) {
		t.Fatalf("remove: %v", err)
	}
}

func TestPruneMissingAndSymlinkBase(t *testing.T) {
	c := pruneTestConfig(t)
	root := t.TempDir()
	if code := prune(c, filepath.Join(root, "none"), pruneOptions{days: 14}); code != 0 {
		t.Fatalf("missing base: exit %d", code)
	}
	os.Mkdir(filepath.Join(root, "real"), 0o755)
	os.Symlink(filepath.Join(root, "real"), filepath.Join(root, "link"))
	if code := prune(c, filepath.Join(root, "link"), pruneOptions{days: 14}); code != 1 {
		t.Fatalf("symlinked base: exit %d", code)
	}
}

func TestParsePrune(t *testing.T) {
	c := defaultConfig()
	if o, err := parsePrune(c, nil); err != nil || o.days != 14 || o.dryRun {
		t.Fatalf("defaults: %+v %v", o, err)
	}
	if o, err := parsePrune(c, []string{"--days", "3", "-n"}); err != nil || o.days != 3 || !o.dryRun {
		t.Fatalf("flags: %+v %v", o, err)
	}
	for _, bad := range [][]string{{"--days"}, {"--days", "0"}, {"--days", "x"}, {"--all"}} {
		if _, err := parsePrune(c, bad); err == nil {
			t.Errorf("%v accepted", bad)
		}
	}
	c.PruneAfterDays = 0
	if o, _ := parsePrune(c, nil); o.days != 0 {
		t.Fatalf("disabled default: %+v", o)
	}
	if code := prune(pruneTestConfig(t), t.TempDir(), pruneOptions{days: 0}); code != 0 {
		t.Fatalf("disabled: exit %d", code)
	}
}
