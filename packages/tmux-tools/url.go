package main

import (
	"os/exec"
	"regexp"
	"strings"
	"syscall"
)

// runOpenURL is tmux-tools copy open-url <pane> <client>: C-Enter in copy mode
// (tools/copy.conf) runs it to open the link under the cursor in the browser;
// copy mode stays as it was. It gets the pane, and the client that pressed the
// key, which is told when the cursor is on no link.
//
// A link a program marked as one (OSC 8: Claude's Markdown links, which show
// only their text) is tmux's copy_cursor_hyperlink. Otherwise it is the
// http(s) URL in copy_cursor_word, the word under the cursor, which tmux
// follows onto the next line when the URL wrapped. That word also ends at
// word-separators, which a URL is full of (: / .), so they are emptied for that
// one read, which leaves only spaces, and put back from @ws right after. The
// binding runs this without -b, so keys pressed meanwhile wait, and none moves
// by words with the separators emptied. The URL then loses what prose puts
// after a link (linkUnderCursor). It was scripts/open-url.sh.
func runOpenURL(args []string) {
	pane, client := arg(args, 0), arg(args, 1)
	t := execTmux{}
	found, _ := t.run([]string{
		"set", "-gF", "@ws", "#{word-separators}", ";",
		"set", "-g", "word-separators", "", ";",
		"display", "-p", "-t", pane, "#{copy_cursor_hyperlink}", ";",
		"display", "-p", "-t", pane, "#{copy_cursor_word}",
	})
	_, _ = t.run([]string{"set", "-gF", "word-separators", "#{@ws}", ";", "set", "-gu", "@ws"})
	lines := strings.Split(found, "\n")
	url := linkUnderCursor(lines[0], arg(lines, 1))
	if url == "" {
		_, _ = t.run([]string{"display", "-c", client, "No link under the cursor"})
		return
	}
	// Detached and not waited for: xdg-open can wait for a browser it starts,
	// and the keys wait for this.
	opener := "open"
	if _, err := exec.LookPath("xdg-open"); err == nil {
		opener = "xdg-open"
	}
	cmd := exec.Command(opener, url)
	cmd.SysProcAttr = &syscall.SysProcAttr{Setsid: true}
	_ = cmd.Start()
}

// wordURL is an http(s) URL in a word: up to a character no URL holds bare.
var wordURL = regexp.MustCompile("https?://[^<>\"{}|\\\\^`]+")

// linkUnderCursor is the link a program marked, or the URL in the word under
// the cursor, without what prose puts after a link: . , ; : ! ? ' and a ) or ]
// that closes nothing in the URL (a Wikipedia link keeps its own). Nothing
// when there is neither.
func linkUnderCursor(hyperlink, word string) string {
	if strings.HasPrefix(hyperlink, "http://") || strings.HasPrefix(hyperlink, "https://") {
		return hyperlink
	}
	url := wordURL.FindString(word)
	for url != "" {
		end := url[len(url)-1]
		switch {
		case strings.IndexByte(".,;:!?'", end) >= 0,
			end == ')' && strings.Count(url, "(") < strings.Count(url, ")"),
			end == ']' && strings.Count(url, "[") < strings.Count(url, "]"):
			url = url[:len(url)-1]
		default:
			return url
		}
	}
	return url
}
