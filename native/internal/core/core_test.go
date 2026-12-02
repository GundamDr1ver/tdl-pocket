package core

import (
	"bytes"
	"context"
	"os"
	"path/filepath"
	"testing"
)

func TestParseLink(t *testing.T) {
	for _, tc := range []struct {
		raw     string
		channel int64
		name    string
		id      int
	}{
		{"https://t.me/telegram/123", 0, "telegram", 123},
		{"t.me/c/1234567890/42", 1234567890, "", 42},
		{"t.me/c/3456789012/42", 3456789012, "", 42},
		{"https://t.me/c/1234567890/7/42?thread=7", 1234567890, "", 42},
		{"https://t.me/group/7/42", 0, "group", 42},
		{"https://t.me/s/telegram/123?single", 0, "telegram", 123},
	} {
		got, err := ParseLink(tc.raw)
		if err != nil || got.ChannelID != tc.channel || got.Username != tc.name || got.MessageID != tc.id {
			t.Fatalf("%s: %+v %v", tc.raw, got, err)
		}
	}
	for _, raw := range []string{"https://evil.test/a/1", "https://t.me.evil.test/a/1", "https://x@t.me/a/1", "http://t.me/a/1", "https://t.me/+invite", "https://t.me/a/-1", "https://t.me/c/0/1", "https://t.me/a/2147483648", "https://t.me/a/1?comment=2", "https://t.me/a/b/3", "https://t.me/a%2Fb/1"} {
		if _, err := ParseLink(raw); err == nil {
			t.Errorf("accepted %q", raw)
		}
	}
}

func TestSafeName(t *testing.T) {
	for _, raw := range []string{"../../secret.mov", "..\\secret.mov", ".", "\x00hi/file.mp4"} {
		name := SafeName(raw)
		if name == "" || name == "." || filepath.Base(name) != name || bytes.ContainsAny([]byte(name), "\\\x00") {
			t.Fatalf("unsafe %q", name)
		}
	}
}

func TestEncryptedSession(t *testing.T) {
	s := &EncryptedStorage{Path: filepath.Join(t.TempDir(), "session"), Key: bytes.Repeat([]byte{7}, 32)}
	ctx := context.Background()
	secret := []byte("private telegram auth key")
	if err := s.StoreSession(ctx, secret); err != nil {
		t.Fatal(err)
	}
	disk, _ := os.ReadFile(s.Path)
	if bytes.Contains(disk, secret) {
		t.Fatal("plaintext session")
	}
	got, err := s.LoadSession(ctx)
	if err != nil || !bytes.Equal(got, secret) {
		t.Fatalf("round trip: %q %v", got, err)
	}
	s.Key[0] ^= 1
	if _, err := s.LoadSession(ctx); err == nil {
		t.Fatal("accepted wrong key")
	}
	s.Key[0] ^= 1
	disk[len(disk)-1] ^= 1
	if err := os.WriteFile(s.Path, disk, 0600); err != nil {
		t.Fatal(err)
	}
	if _, err := s.LoadSession(ctx); err == nil {
		t.Fatal("accepted corrupted data")
	}
}
