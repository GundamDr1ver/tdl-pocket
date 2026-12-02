package mobile

import (
	"context"
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"sync"
	"testing"

	"github.com/gotd/td/session"
	"github.com/gotd/td/tg"
	"local/tdlpocket/internal/core"
)

func TestMessageMedia(t *testing.T) {
	got, err := messageFile(&tg.Message{Noforwards: true, Media: &tg.MessageMediaDocument{Document: &tg.Document{
		ID: 7, AccessHash: 8, DCID: 4, Size: 1024, FileReference: []byte{9}, MimeType: "video/mp4",
		Attributes: []tg.DocumentAttributeClass{&tg.DocumentAttributeFilename{FileName: "../../movie.mp4"}},
	}}})
	if err != nil || got.name != "movie.mp4" || got.dc != 4 || got.size != 1024 || got.mimeType != "video/mp4" {
		t.Fatalf("%+v %v", got, err)
	}
	location := got.location.(*tg.InputDocumentFileLocation)
	if location.ID != 7 || location.AccessHash != 8 || len(location.FileReference) != 1 || location.ThumbSize != "" {
		t.Fatal("wrong document location")
	}
	photo, err := messageFile(&tg.Message{Media: &tg.MessageMediaPhoto{Photo: &tg.Photo{ID: 5, DCID: 2,
		Sizes: []tg.PhotoSizeClass{&tg.PhotoSize{Type: "m", Size: 100}, &tg.PhotoSizeProgressive{Type: "y", Sizes: []int{50, 200, 400}}},
	}}})
	if err != nil || photo.size != 400 || photo.location.(*tg.InputPhotoFileLocation).ThumbSize != "y" {
		t.Fatalf("%+v %v", photo, err)
	}
	if _, err := messageFile(&tg.Message{}); err == nil {
		t.Fatal("accepted text-only message")
	}
}

func TestFreshSession(t *testing.T) {
	s := sessionStorage{&core.EncryptedStorage{Path: filepath.Join(t.TempDir(), "session"), Key: make([]byte, 32)}}
	if _, err := s.LoadSession(context.Background()); !errors.Is(err, session.ErrNotFound) {
		t.Fatal(err)
	}
}

func TestParallelProgressAndEvents(t *testing.T) {
	e := &Engine{}
	f, err := os.CreateTemp(t.TempDir(), "file")
	if err != nil {
		t.Fatal(err)
	}
	defer f.Close()
	w := &progressWriter{file: f, engine: e, total: 4096}
	var wg sync.WaitGroup
	for i := 0; i < 4; i++ {
		wg.Add(1)
		go func(i int) {
			defer wg.Done()
			if _, err := w.WriteAt(make([]byte, 1024), int64(i*1024)); err != nil {
				t.Error(err)
			}
		}(i)
	}
	wg.Wait()
	if w.done != 4096 {
		t.Fatal(w.done)
	}
	for i := 0; i < 1000; i++ {
		e.emit(event{Kind: "progress", Done: int64(i)})
	}
	e.emit(event{Kind: "complete"})
	var events []event
	if err := json.Unmarshal([]byte(e.Poll()), &events); err != nil {
		t.Fatal(err)
	}
	if len(events) != 2 || events[0].Done != 999 || events[1].Kind != "complete" {
		t.Fatal(events)
	}
	if e.Poll() != "[]" {
		t.Fatal("events not drained")
	}
}

func TestEngineValidation(t *testing.T) {
	if _, err := NewEngine(1, "invalid", t.TempDir(), t.TempDir(), make([]byte, 32)); err == nil {
		t.Fatal("accepted invalid credentials")
	}
	e := &Engine{}
	if err := e.Download("https://t.me/telegram/1"); err == nil {
		t.Fatal("download before login")
	}
	if err := e.Submit("12345"); err == nil {
		t.Fatal("unsolicited code accepted")
	}
}
