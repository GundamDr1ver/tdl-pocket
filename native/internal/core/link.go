package core

import (
	"fmt"
	"net/url"
	"path/filepath"
	"strconv"
	"strings"
	"unicode"
)

type MessageLink struct {
	Username  string
	ChannelID int64
	MessageID int
}

func ParseLink(raw string) (MessageLink, error) {
	var result MessageLink
	raw = strings.TrimSpace(raw)
	if strings.HasPrefix(raw, "t.me/") {
		raw = "https://" + raw
	}
	u, err := url.Parse(raw)
	if err != nil || u.Scheme != "https" || (u.Host != "t.me" && u.Host != "telegram.me") || u.User != nil || u.Fragment != "" {
		return result, fmt.Errorf("请粘贴完整的 https://t.me/… 消息链接")
	}
	if u.Query().Has("comment") {
		return result, fmt.Errorf("请从讨论组内复制消息链接，不支持频道的 comment 链接")
	}
	parts := strings.Split(strings.Trim(u.Path, "/"), "/")
	if len(parts) > 0 && parts[0] == "s" {
		parts = parts[1:]
	}
	if len(parts) < 2 {
		return result, fmt.Errorf("链接必须指向一条消息")
	}
	if parts[0] == "c" {
		if len(parts) != 3 && len(parts) != 4 {
			return result, fmt.Errorf("私密消息链接格式不正确")
		}
		result.ChannelID, err = strconv.ParseInt(parts[1], 10, 64)
		if err != nil || result.ChannelID <= 0 {
			return result, fmt.Errorf("频道 ID 无效")
		}
	} else {
		if len(parts) != 2 && len(parts) != 3 {
			return result, fmt.Errorf("消息链接格式不正确")
		}
		for _, c := range parts[0] {
			if !(c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z' || c >= '0' && c <= '9' || c == '_') {
				return result, fmt.Errorf("频道用户名无效")
			}
		}
		if parts[0] == "" {
			return result, fmt.Errorf("频道用户名为空")
		}
		result.Username = parts[0]
	}
	// A topic ID is navigation metadata; the final component identifies the message.
	ids := parts[1:]
	if result.ChannelID != 0 {
		ids = parts[2:]
	}
	for _, part := range ids {
		id, parseErr := strconv.ParseInt(part, 10, 32)
		if parseErr != nil || id <= 0 {
			return result, fmt.Errorf("消息或话题 ID 无效")
		}
	}
	id, err := strconv.ParseInt(parts[len(parts)-1], 10, 32)
	if err != nil || id <= 0 {
		return result, fmt.Errorf("消息 ID 无效")
	}
	result.MessageID = int(id)
	return result, nil
}

func SafeName(name string) string {
	name = filepath.Base(strings.ReplaceAll(name, "\\", "/"))
	name = strings.Map(func(r rune) rune {
		if unicode.IsControl(r) || strings.ContainsRune(":/\\", r) {
			return '_'
		}
		return r
	}, name)
	name = strings.Trim(name, ". ")
	if name == "" {
		name = "file"
	}
	// Leave room for a collision-free prefix within the filesystem's byte limit.
	ext := filepath.Ext(name)
	if len(ext) > 32 {
		ext = ""
	}
	stem := strings.TrimSuffix(name, ext)
	for len(stem)+len(ext) > 180 {
		runes := []rune(stem)
		stem = string(runes[:len(runes)-1])
	}
	return stem + ext
}
