package core

import (
	"archive/zip"
	"bytes"
	"encoding/hex"
	"errors"
	"strings"
	"testing"
)

func TestCompleteFilename(t *testing.T) {
	mp4, _ := hex.DecodeString("000000186674797069736f6d0000020069736f6d6d703432")
	m4a, _ := hex.DecodeString("00000018667479704d344120000000004d3441206d703432")
	heic, _ := hex.DecodeString("000000186674797068656963000000006d69663168656963")
	unknown := []byte{0, 1, 2, 3, 0, 255}
	var archive bytes.Buffer
	writer := zip.NewWriter(&archive)
	entry, err := writer.Create("data.txt")
	if err != nil {
		t.Fatal(err)
	}
	if _, err = entry.Write([]byte("container content")); err != nil {
		t.Fatal(err)
	}
	if err = writer.Close(); err != nil {
		t.Fatal(err)
	}
	for _, tc := range []struct {
		name, hint string
		data       []byte
		want       string
	}{
		{"视频", "application/octet-stream", mp4, "视频.mp4"},
		{"audio", "", m4a, "audio.m4a"},
		{"image", "", heic, "image.heic"},
		{"photo", "", []byte{0xff, 0xd8, 0xff, 0xe0}, "photo.jpg"},
		{"picture.bin", "video/mp4", []byte("\x89PNG\r\n\x1a\n"), "picture.png"},
		{"paper.DAT", "", []byte("%PDF-1.7\n"), "paper.pdf"},
		{"movie", "video/mp4; charset=binary", unknown, "movie.mp4"},
		{"notes", "text/plain", []byte("Hello world\n"), "notes.txt"},
		{"report", "application/vnd.openxmlformats-officedocument.wordprocessingml.document", archive.Bytes(), "report.docx"},
		{"already.MP4", "", mp4, "already.MP4"},
		{"book.docx", "application/zip", unknown, "book.docx"},
		{"backup.tar.gz", "", unknown, "backup.tar.gz"},
		{"mystery", "not-a-mime", unknown, "mystery.bin"},
		{"mystery.dat", "", unknown, "mystery.dat"},
		{"../../movie", "", mp4, "movie.mp4"},
	} {
		t.Run(tc.name, func(t *testing.T) {
			got, err := CompleteFilename(tc.name, tc.hint, bytes.NewReader(tc.data))
			if err != nil || got != tc.want {
				t.Fatalf("got %q, %v; want %q", got, err, tc.want)
			}
		})
	}
}

func TestLongFilenameKeepsExtension(t *testing.T) {
	name := strings.Repeat("文件", 100)
	got, err := CompleteFilename(name, "", strings.NewReader("%PDF-1.7\n"))
	if err != nil || len(got) > 180 || !strings.HasSuffix(got, ".pdf") {
		t.Fatalf("%q %v", got, err)
	}
	if got := SafeName(name + ".mp4"); len(got) > 180 || !strings.HasSuffix(got, ".mp4") {
		t.Fatal(got)
	}
}

type brokenReader struct{ err error }

func (r brokenReader) Read([]byte) (int, error) { return 0, r.err }

func TestFilenameDetectionReadError(t *testing.T) {
	want := errors.New("disk read failed")
	if _, err := CompleteFilename("movie", "video/mp4", brokenReader{want}); !errors.Is(err, want) {
		t.Fatal(err)
	}
}
