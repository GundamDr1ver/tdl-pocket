package mobile

import (
	"context"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"

	"github.com/gotd/td/telegram/downloader"
	"github.com/gotd/td/telegram/query"
	"github.com/gotd/td/tg"
	"local/tdlpocket/internal/core"
)

func (e *Engine) resolve(ctx context.Context, link core.MessageLink) (*tg.InputChannel, error) {
	api := e.client.API()
	if link.Username != "" {
		resolved, err := api.ContactsResolveUsername(ctx, &tg.ContactsResolveUsernameRequest{Username: link.Username})
		if err != nil {
			return nil, err
		}
		peer, ok := resolved.Peer.(*tg.PeerChannel)
		if !ok {
			return nil, fmt.Errorf("此链接不是频道或超级群组消息")
		}
		for _, chat := range resolved.Chats {
			if ch, ok := chat.(*tg.Channel); ok && ch.ID == peer.ChannelID {
				return &tg.InputChannel{ChannelID: ch.ID, AccessHash: ch.AccessHash}, nil
			}
		}
		return nil, fmt.Errorf("无法解析频道")
	}
	if ch, ok := e.channels[link.ChannelID]; ok {
		return ch, nil
	}
	e.emit(event{Kind: "status", Text: "正在查找已加入的私密频道…"})
	for _, folder := range []int{0, 1} {
		it := query.GetDialogs(api).FolderID(folder).BatchSize(100).Iter()
		for it.Next(ctx) {
			if ch, ok := it.Value().Peer.(*tg.InputPeerChannel); ok {
				e.channels[ch.ChannelID] = &tg.InputChannel{ChannelID: ch.ChannelID, AccessHash: ch.AccessHash}
				if ch.ChannelID == link.ChannelID {
					return e.channels[ch.ChannelID], nil
				}
			}
		}
		if err := it.Err(); err != nil {
			return nil, err
		}
	}
	return nil, fmt.Errorf("找不到这个私密频道，请确认当前账号已加入且能查看该消息")
}

type mediaFile struct {
	location tg.InputFileLocationClass
	dc       int
	size     int64
	name     string
	mimeType string
}

func messageFile(msg *tg.Message) (mediaFile, error) {
	switch media := msg.Media.(type) {
	case *tg.MessageMediaDocument:
		doc, ok := media.Document.(*tg.Document)
		if !ok {
			break
		}
		name := ""
		for _, attr := range doc.Attributes {
			if f, ok := attr.(*tg.DocumentAttributeFilename); ok {
				name = f.FileName
			}
		}
		if name == "" {
			name = fmt.Sprintf("media_%d", doc.ID)
		}
		return mediaFile{location: &tg.InputDocumentFileLocation{ID: doc.ID, AccessHash: doc.AccessHash, FileReference: doc.FileReference}, dc: doc.DCID, size: doc.Size, name: core.SafeName(name), mimeType: doc.MimeType}, nil
	case *tg.MessageMediaPhoto:
		photo, ok := media.Photo.(*tg.Photo)
		if !ok {
			break
		}
		var size int64
		thumb := ""
		for _, raw := range photo.Sizes {
			var n int
			var typ string
			switch s := raw.(type) {
			case *tg.PhotoSize:
				n, typ = s.Size, s.Type
			case *tg.PhotoSizeProgressive:
				typ = s.Type
				for _, v := range s.Sizes {
					if v > n {
						n = v
					}
				}
			}
			if int64(n) > size {
				size, thumb = int64(n), typ
			}
		}
		if thumb == "" {
			return mediaFile{}, fmt.Errorf("此照片没有可下载的尺寸")
		}
		return mediaFile{location: &tg.InputPhotoFileLocation{ID: photo.ID, AccessHash: photo.AccessHash, FileReference: photo.FileReference, ThumbSize: thumb}, dc: photo.DCID, size: size, name: fmt.Sprintf("photo_%d.jpg", photo.ID)}, nil
	}
	return mediaFile{}, fmt.Errorf("这条消息没有可下载的照片、视频或文件；相册请逐条复制消息链接")
}

func (e *Engine) download(ctx context.Context, raw string) error {
	link, err := core.ParseLink(raw)
	if err != nil {
		return err
	}
	e.emit(event{Kind: "status", Text: "正在读取消息…"})
	resolveCtx, cancel := context.WithTimeout(ctx, 90*time.Second)
	channel, err := e.resolve(resolveCtx, link)
	if err != nil {
		cancel()
		return err
	}
	result, err := e.client.API().ChannelsGetMessages(resolveCtx, &tg.ChannelsGetMessagesRequest{Channel: channel, ID: []tg.InputMessageClass{&tg.InputMessageID{ID: link.MessageID}}})
	cancel()
	if err != nil {
		return err
	}
	var messages []tg.MessageClass
	switch r := result.(type) {
	case *tg.MessagesChannelMessages:
		messages = r.Messages
	case *tg.MessagesMessages:
		messages = r.Messages
	case *tg.MessagesMessagesSlice:
		messages = r.Messages
	}
	var media mediaFile
	found := false
	for _, raw := range messages {
		if msg, ok := raw.(*tg.Message); ok && msg.ID == link.MessageID {
			media, err = messageFile(msg)
			if err != nil {
				return err
			}
			found = true
			break
		}
	}
	if !found {
		return fmt.Errorf("消息已删除，或当前账号无权访问")
	}
	file, err := os.CreateTemp(e.root, "download-*.part")
	if err != nil {
		return err
	}
	defer os.Remove(file.Name())
	defer file.Close()
	api := e.client.API()
	if media.dc != e.client.Config().ThisDC {
		conn, err := e.client.DC(ctx, media.dc, 2)
		if err != nil {
			return err
		}
		defer conn.Close()
		api = tg.NewClient(conn)
	}
	e.emit(event{Kind: "progress", Text: media.name, Total: media.size})
	w := &progressWriter{file: file, engine: e, total: media.size, name: media.name}
	_, err = downloader.NewDownloader().WithPartSize(512*1024).Download(api, media.location).WithThreads(2).Parallel(ctx, w)
	if err != nil {
		return err
	}
	if err = ctx.Err(); err != nil {
		return err
	}
	info, err := file.Stat()
	if err != nil {
		return err
	}
	if media.size > 0 && info.Size() != media.size {
		return fmt.Errorf("文件不完整：收到 %d / %d 字节，请重试", info.Size(), media.size)
	}
	media.name, err = core.CompleteFilename(media.name, media.mimeType, io.NewSectionReader(file, 0, info.Size()))
	if err != nil {
		return fmt.Errorf("识别文件类型：%w", err)
	}
	if err = file.Sync(); err != nil {
		return err
	}
	if err = file.Close(); err != nil {
		return err
	}
	// The random temporary basename prevents repeated downloads from overwriting files.
	token := strings.TrimSuffix(strings.TrimPrefix(filepath.Base(file.Name()), "download-"), ".part")
	name := fmt.Sprintf("%d_%s_%s", link.MessageID, token, media.name)
	path := filepath.Join(e.output, name)
	if err = os.Rename(file.Name(), path); err != nil {
		return err
	}
	e.emit(event{Kind: "complete", Text: media.name, Path: path, Done: info.Size(), Total: info.Size()})
	return nil
}

type progressWriter struct {
	mu          sync.Mutex
	file        *os.File
	engine      *Engine
	done, total int64
	name        string
	last        time.Time
}

func (w *progressWriter) WriteAt(p []byte, off int64) (int, error) {
	n, err := w.file.WriteAt(p, off)
	w.mu.Lock()
	defer w.mu.Unlock()
	w.done += int64(n)
	if time.Since(w.last) >= 250*time.Millisecond {
		w.last = time.Now()
		w.engine.emit(event{Kind: "progress", Text: w.name, Done: w.done, Total: w.total})
	}
	return n, err
}
