// Package mobile exposes the small, asynchronous API used by the iOS app.
package mobile

import (
	"context"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"

	"github.com/gotd/td/session"
	"github.com/gotd/td/telegram"
	"github.com/gotd/td/telegram/auth"
	"github.com/gotd/td/tg"
	"local/tdlpocket/internal/core"
)

type event struct {
	Kind  string `json:"kind"`
	Text  string `json:"text,omitempty"`
	Path  string `json:"path,omitempty"`
	Done  int64  `json:"done,omitempty"`
	Total int64  `json:"total,omitempty"`
}

type request struct {
	link   string
	ctx    context.Context
	cancel context.CancelFunc
}

// Engine owns a single Telegram connection and at most one download.
type Engine struct {
	mu                            sync.Mutex
	events                        []event
	client                        *telegram.Client
	ctx                           context.Context
	cancel                        context.CancelFunc
	downloadCancel                context.CancelFunc
	inputs                        chan string
	requests                      chan request
	started, ready, busy, waiting bool
	root, output                  string
	channels                      map[int64]*tg.InputChannel
}

type sessionStorage struct{ *core.EncryptedStorage }

func (s sessionStorage) LoadSession(ctx context.Context) ([]byte, error) {
	b, err := s.EncryptedStorage.LoadSession(ctx)
	if os.IsNotExist(err) {
		return nil, session.ErrNotFound
	}
	return b, err
}

func NewEngine(apiID int, apiHash, root, output string, key []byte) (*Engine, error) {
	hash, err := hex.DecodeString(apiHash)
	if apiID <= 0 || len(hash) != 16 || err != nil {
		return nil, fmt.Errorf("请填写正确的 API ID 和 32 位 API Hash")
	}
	if len(key) != 32 {
		return nil, fmt.Errorf("本机会话密钥无效")
	}
	for _, path := range []string{root, output} {
		if !filepath.IsAbs(path) {
			return nil, fmt.Errorf("存储路径必须是绝对路径")
		}
		if err := os.MkdirAll(path, 0700); err != nil {
			return nil, err
		}
	}
	ctx, cancel := context.WithCancel(context.Background())
	e := &Engine{ctx: ctx, cancel: cancel, inputs: make(chan string, 1), requests: make(chan request, 1), root: root, output: output, channels: make(map[int64]*tg.InputChannel)}
	e.client = telegram.NewClient(apiID, apiHash, telegram.Options{
		SessionStorage: sessionStorage{&core.EncryptedStorage{Path: filepath.Join(root, "session.enc"), Key: append([]byte(nil), key...)}},
		NoUpdates:      true,
		Device:         telegram.DeviceConfig{DeviceModel: "iPhone", SystemVersion: "iOS", AppVersion: "TDL Pocket 0.1.1", SystemLangCode: "zh-hans", LangCode: "en"},
		DialTimeout:    20 * time.Second,
	})
	return e, nil
}

func (e *Engine) emit(ev event) {
	e.mu.Lock()
	defer e.mu.Unlock()
	if ev.Kind == "progress" && len(e.events) > 0 && e.events[len(e.events)-1].Kind == "progress" {
		e.events[len(e.events)-1] = ev
	} else {
		e.events = append(e.events, ev)
	}
}

// Poll drains events without blocking the main thread.
func (e *Engine) Poll() string {
	e.mu.Lock()
	defer e.mu.Unlock()
	if len(e.events) == 0 {
		return "[]"
	}
	b, _ := json.Marshal(e.events)
	e.events = nil
	return string(b)
}

func (e *Engine) Start(phone string) error {
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.started {
		return fmt.Errorf("连接已经启动")
	}
	e.started = true
	go e.run(phone)
	return nil
}

func (e *Engine) run(phone string) {
	err := e.client.Run(e.ctx, func(ctx context.Context) error {
		loginCtx, cancel := context.WithTimeout(ctx, 5*time.Minute)
		err := e.client.Auth().IfNecessary(loginCtx, auth.NewFlow(&authenticator{engine: e, phone: phone}, auth.SendCodeOptions{}))
		cancel()
		if err != nil {
			return err
		}
		e.mu.Lock()
		e.ready = true
		e.mu.Unlock()
		e.emit(event{Kind: "ready", Text: "已连接 Telegram"})
		for {
			select {
			case <-ctx.Done():
				return ctx.Err()
			case job := <-e.requests:
				err := e.download(job.ctx, job.link)
				job.cancel()
				e.mu.Lock()
				e.busy = false
				e.downloadCancel = nil
				e.mu.Unlock()
				if errors.Is(err, context.Canceled) {
					e.emit(event{Kind: "cancelled", Text: "已取消下载"})
				} else if err != nil {
					e.emit(event{Kind: "downloadError", Text: err.Error()})
				}
			}
		}
	})
	e.mu.Lock()
	e.ready = false
	e.busy = false
	e.waiting = false
	e.mu.Unlock()
	if err != nil && e.ctx.Err() == nil {
		e.emit(event{Kind: "connectionError", Text: err.Error()})
	}
	e.emit(event{Kind: "stopped"})
}

func (e *Engine) Submit(value string) error {
	e.mu.Lock()
	defer e.mu.Unlock()
	if !e.waiting {
		return fmt.Errorf("当前没有等待输入的登录步骤")
	}
	if value == "" {
		return fmt.Errorf("输入不能为空")
	}
	e.waiting = false
	e.inputs <- value
	return nil
}

func (e *Engine) Download(link string) error {
	if _, err := core.ParseLink(link); err != nil {
		return err
	}
	e.mu.Lock()
	defer e.mu.Unlock()
	if !e.ready {
		return fmt.Errorf("请先连接 Telegram")
	}
	if e.busy {
		return fmt.Errorf("请等待当前下载完成")
	}
	ctx, cancel := context.WithCancel(e.ctx)
	e.busy = true
	e.downloadCancel = cancel
	e.requests <- request{link: link, ctx: ctx, cancel: cancel}
	return nil
}

func (e *Engine) CancelDownload() {
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.downloadCancel != nil {
		e.downloadCancel()
	}
}

// Close requests shutdown; the stopped event confirms no more files can be written.
func (e *Engine) Close() { e.cancel() }

type authenticator struct {
	engine *Engine
	phone  string
}

func (a *authenticator) Phone(context.Context) (string, error) {
	phone := strings.TrimSpace(a.phone)
	if !strings.HasPrefix(phone, "+") || len(phone) < 7 {
		return "", fmt.Errorf("请输入带国家区号的手机号，例如 +86…")
	}
	return phone, nil
}
func (a *authenticator) ask(ctx context.Context, kind, text string) (string, error) {
	a.engine.mu.Lock()
	a.engine.waiting = true
	a.engine.mu.Unlock()
	a.engine.emit(event{Kind: kind, Text: text})
	select {
	case <-ctx.Done():
		return "", ctx.Err()
	case value := <-a.engine.inputs:
		return value, nil
	}
}
func (a *authenticator) Code(ctx context.Context, _ *tg.AuthSentCode) (string, error) {
	return a.ask(ctx, "code", "输入 Telegram 发来的验证码，请先查看已登录设备中的 Telegram 消息")
}
func (a *authenticator) Password(ctx context.Context) (string, error) {
	return a.ask(ctx, "password", "输入 Telegram 两步验证密码")
}
func (a *authenticator) SignUp(context.Context) (auth.UserInfo, error) {
	return auth.UserInfo{}, fmt.Errorf("请先使用官方 Telegram 注册账号")
}
func (a *authenticator) AcceptTermsOfService(context.Context, tg.HelpTermsOfService) error {
	return fmt.Errorf("请先在官方 Telegram 完成账号注册")
}
