package main

// `fm-query preview PATH [LINE [QUERY]]` is what fzf shows beside the file
// picker and the search (fm.sh), which run it at every move of the cursor. A
// folder is listed by ls. A file is shown under its name: the lines that fit
// around LINE, the search's match, or from the top without one, coloured by
// tree-sitter, or by bat for a file it has no grammar for, QUERY's terms
// reverse-videoed by the matcher that lists the rows (mark), and each line after
// its number, LINE's in reverse.

import (
	"bufio"
	"bytes"
	"cmp"
	"errors"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"unicode"
)

// The highlighters see this many lines before the window and after it too, so
// that one that opens or ends inside a block comment, a string or a heredoc is
// coloured as in the whole file. (Nix, the slowest grammar here, highlights
// about 8 lines a millisecond.)
const (
	linesBefore = 300
	linesAfter  = 100
)

// The gutter's colours: a line's number, and the match's.
const (
	numberColor = "\033[38;2;75;88;110m"
	matchColor  = "\033[7m"
	colorReset  = "\033[0m"
)

// preview writes the preview of the file or folder called name for line, the
// match's number, or "", and query. fzf also runs it for an empty list, with no
// name: anything but a regular file or a folder shows nothing, as reading a
// device like /dev/zero would never end, and a FIFO would block.
func preview(w io.Writer, name, line, query string) error {
	info, err := os.Stat(name)
	if err != nil || !info.IsDir() && !info.Mode().IsRegular() {
		return nil
	}
	cols := envNumber("FZF_PREVIEW_COLUMNS", 100)
	if info.IsDir() {
		// -q prints a control character in a name as ?, so none reaches fzf.
		ls := exec.Command("ls", "-C", "--almost-all", "--color", "-q", "--width", strconv.Itoa(cols), "--", name)
		ls.Stdout, ls.Stderr = w, os.Stderr
		return ls.Run()
	}

	// The two lines fm.sh has fzf keep at the top (~2). A newline in the name
	// would push them down, and an escape sequence drive the terminal.
	if _, err := io.WriteString(w, dropControls(name)+"\n\n"); err != nil {
		return err
	}
	f, err := os.Open(name)
	if err != nil {
		return err
	}
	defer func() { _ = f.Close() }() // read only: nothing to lose

	match, err := strconv.Atoi(line)
	if err != nil {
		match = 0
	}
	win := windowFor(envNumber("FZF_PREVIEW_LINES", 40), match)
	base := filepath.Base(name)
	r := bufio.NewReaderSize(f, 64<<10)
	scope := ""
	if !strings.Contains(base, ".") {
		head, _ := r.Peek(256) // fewer bytes in a shorter file
		scope = scriptScope(head)
	}
	from := max(win.first-linesBefore, 1)
	// A line is cut to twice what the preview shows: a minified one would
	// otherwise be coloured, marked and handed to fzf whole.
	text, err := readLines(r, from, win.last+linesAfter, cols*2)
	if err != nil {
		return err
	}
	colored := treeSitter(text, base, scope)
	if colored == "" {
		colored = bat(text, base)
	}
	var marked strings.Builder
	if err := mark(strings.NewReader(colored), &marked, query); err != nil {
		return err
	}
	_, err = io.WriteString(w, number(colored, marked.String(), from, win))
	return err
}

// envNumber is the size fzf gives in the environment variable name, or
// fallback without one.
func envNumber(name string, fallback int) int {
	n, err := strconv.Atoi(os.Getenv(name))
	if err != nil || n < 1 {
		return fallback
	}
	return n
}

// dropControls is s without its control characters.
func dropControls(s string) string {
	return strings.Map(func(r rune) rune {
		if unicode.IsControl(r) {
			return -1
		}
		return r
	}, s)
}

// window is the lines a preview shows, first to last, and the match among them,
// 0 for none.
type window struct{ first, last, match int }

// windowFor returns the window that fills a preview of height lines below its
// two header lines, with the match in the middle: fm.sh scrolls the preview to
// its top (no +{3} offset), so the lines before the match are what places it.
// Near the top of the file, or without a match, it starts at line 1.
func windowFor(height, match int) window {
	rows := max(height-2, 1)
	first := max(match-(rows-1)/2, 1)
	return window{first, first + rows - 1, match}
}

// readLines returns lines first to last of r, each cut to clip characters and
// ended by a newline. It leaves out every control character but the tab, so no
// escape sequence in the file (an OSC 8 link, say) reaches fzf, and a CRLF file
// shows like any other. A byte that isn't UTF-8 becomes U+FFFD.
func readLines(r *bufio.Reader, first, last, clip int) (string, error) {
	var b strings.Builder
	for n := 1; n <= last; n++ {
		var err error
		if n < first {
			err = skipLine(r)
		} else {
			err = copyLine(&b, r, clip)
		}
		if errors.Is(err, io.EOF) {
			break
		}
		if err != nil {
			return "", err
		}
	}
	return b.String(), nil
}

// copyLine copies r's next line to b as readLines says. It returns io.EOF with
// r's last line, when no newline ends it, and past it, where it copies nothing.
func copyLine(b *strings.Builder, r *bufio.Reader, clip int) error {
	for shown, started := 0, false; ; started = true {
		c, _, err := r.ReadRune()
		switch {
		case err != nil:
			if started {
				b.WriteByte('\n')
			}
			return err
		case c == '\n':
			b.WriteByte('\n')
			return nil
		case c != '\t' && unicode.IsControl(c):
			continue
		case shown == clip:
			b.WriteByte('\n')
			return skipLine(r)
		}
		b.WriteRune(c)
		shown++
	}
}

// skipLine reads r past its next newline, however long the line is.
func skipLine(r *bufio.Reader) error {
	for {
		if _, err := r.ReadSlice('\n'); !errors.Is(err, bufio.ErrBufferFull) {
			return err
		}
	}
}

// scriptScope returns the tree-sitter scope for the interpreter named on the #!
// line that head, a file's start, opens with, or "" without one it knows.
// tree-sitter picks a grammar by the file's name alone, and a script's often
// has no extension.
func scriptScope(head []byte) string {
	line, _, _ := bytes.Cut(bytes.ReplaceAll(head, []byte{0}, nil), []byte("\n"))
	interpreter, ok := bytes.CutPrefix(line, []byte("#!"))
	if !ok {
		return ""
	}
	words := strings.Fields(string(interpreter))
	if len(words) > 0 && filepath.Base(words[0]) == "env" {
		words = words[1:]
		if len(words) > 0 && words[0] == "-S" {
			words = words[1:]
		}
	}
	if len(words) == 0 {
		return ""
	}
	switch name := filepath.Base(words[0]); name {
	case "sh", "ash", "bash", "dash", "ksh", "mksh", "zsh":
		return "source.bash"
	case "node", "nodejs":
		return "source.js"
	default:
		if strings.HasPrefix(name, "python") {
			return "source.python"
		}
	}
	return ""
}

// treeSitter returns text, lines of the file called base, coloured by
// tree-sitter, or "" if it has no grammar for the file or isn't there. It has
// no option for a range of lines, so it gets them as a file of the same name,
// which it picks the grammar by (an extension, or a full name like Makefile),
// or by scope.
//
// It also loads a grammar it finds in its working directory, so it runs in the
// temporary folder and the file sits one level down: in the working directory,
// a previewed tree-sitter.json would be read as a grammar's, whose paths it
// compiles and loads.
//
// fzf kills a preview it no longer shows, which then leaves that folder behind:
// it goes in the folder of the session, which fm.sh removes after fzf
// ($FM_SESSION_DIR), else in the user's runtime one (the claude sandbox shares
// /tmp, while it has a private $XDG_RUNTIME_DIR).
func treeSitter(text, base, scope string) string {
	exe, err := exec.LookPath("tree-sitter")
	if err != nil {
		return ""
	}
	dir, err := os.MkdirTemp(cmp.Or(os.Getenv("FM_SESSION_DIR"), os.Getenv("XDG_RUNTIME_DIR"), os.TempDir()), "fm_ts.")
	if err != nil {
		return ""
	}
	defer func() { _ = os.RemoveAll(dir) }() // fm.sh removes what this can't
	file := filepath.Join("f", base)
	if err := os.Mkdir(filepath.Join(dir, "f"), 0o700); err != nil {
		return ""
	}
	if err := os.WriteFile(filepath.Join(dir, file), []byte(text), 0o600); err != nil {
		return ""
	}
	args := []string{"highlight", "-q"}
	if scope != "" {
		args = append(args, "--scope", scope)
	}
	cmd := exec.Command(exe, append(args, file)...)
	cmd.Dir = dir
	out, _ := cmd.Output() // what it coloured, whatever its status
	if s := strings.TrimRight(string(out), "\n"); s != "" {
		return s + "\n"
	}
	return ""
}

// bat returns text, lines of the file called base, coloured by bat, which picks
// its syntax by the name too, or as it is without bat.
func bat(text, base string) string {
	cmd := exec.Command("bat", "--color=always", "--style=plain", "--paging=never", "--file-name="+base)
	cmd.Stdin = strings.NewReader(text)
	out, err := cmd.Output()
	if err != nil && len(out) == 0 {
		return text
	}
	return string(out)
}

// number returns the window's lines, each after its number, from marked, which
// is colored with the query's terms marked and starts at line from of the file.
// A line opens with the colours colored left on before it: tree-sitter colours a
// token that spans lines once, and the number's reset would otherwise end it
// after its first line.
func number(colored, marked string, from int, win window) string {
	if colored == "" {
		return ""
	}
	var b strings.Builder
	width := max(len(strconv.Itoa(win.last)), 3)
	shown := strings.Split(marked, "\n")
	open := ""
	for i, line := range strings.Split(strings.TrimSuffix(colored, "\n"), "\n") {
		n := from + i
		if n > win.last {
			break
		}
		if n >= win.first {
			color := numberColor
			if n == win.match {
				color = matchColor
			}
			fmt.Fprintf(&b, "  %s%*d%s %s%s\n", color, width, n, colorReset, open, shown[i])
		}
		open = carried(open, line)
	}
	return b.String()
}

// carried returns the colour codes in force after line, with those of open in
// force before it: a reset ends them all, and one that opens with a reset
// (ESC[0;) all but its own.
func carried(open, line string) string {
	for {
		i := strings.IndexByte(line, '\033')
		if i < 0 {
			return open
		}
		line = line[i:]
		code := line[:escLen(line)]
		line = line[len(code):]
		switch {
		case !strings.HasPrefix(code, "\033[") || !strings.HasSuffix(code, "m"):
			// not a colour
		case code == colorReset || code == "\033[m":
			open = ""
		case strings.HasPrefix(code, "\033[0;"):
			open = code
		default:
			open += code
		}
	}
}
