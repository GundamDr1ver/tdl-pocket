package core

import (
	"io"
	"mime"
	"path/filepath"
	"strings"

	"github.com/gabriel-vasile/mimetype"
)

// CompleteFilename adds an extension to unnamed/generic files without changing
// existing format-specific suffixes such as .docx, .m4a, or .tar.gz.
func CompleteFilename(name, telegramMIME string, content io.Reader) (string, error) {
	name = SafeName(name)
	ext := filepath.Ext(name)
	generic := strings.EqualFold(ext, ".bin") || strings.EqualFold(ext, ".dat")
	if ext != "" && !generic {
		return name, nil
	}
	detected, err := mimetype.DetectReader(content)
	if err != nil {
		return "", err
	}
	hint, _, _ := mime.ParseMediaType(telegramMIME)
	if metadata := mimetype.Lookup(hint); metadata != nil && metadata.Extension() != "" {
		// Container signatures can be less specific than Telegram's metadata.
		if detected.Is("application/octet-stream") || detected.Is("text/plain") {
			detected = metadata
		} else {
			for parent := metadata.Parent(); parent != nil; parent = parent.Parent() {
				if detected.Is(parent.String()) {
					detected = metadata
					break
				}
			}
		}
	}
	suffix := detected.Extension()
	if suffix == "" {
		if generic {
			return name, nil
		}
		suffix = ".bin"
	}
	if generic {
		name = strings.TrimSuffix(name, ext)
	}
	return SafeName(name + suffix), nil
}
