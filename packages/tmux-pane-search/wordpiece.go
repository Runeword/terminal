package main

import (
	"bufio"
	"fmt"
	"os"
	"strings"
	"unicode"

	"golang.org/x/text/unicode/norm"
)

// wordPiece is the BERT tokenizer the embedding model was trained with, as
// Hugging Face's tokenizers runs it for an uncased BERT vocabulary: the text
// cleaned (control characters out, every kind of space a space), Chinese
// characters set apart, accents stripped, lowercased, split on spaces and
// around each punctuation mark, and each word cut into the longest pieces the
// vocabulary has, a piece after the first written with ##. The tests hold it
// to the reference tokenizer's ids (testdata/reference.json).
type wordPiece struct {
	ids           map[string]int64
	unk, cls, sep int64
}

// maxWordRunes is the longest word tokenized at all; a longer one is [UNK].
const maxWordRunes = 100

func loadWordPiece(path string) (*wordPiece, error) {
	f, err := os.Open(path)
	if err != nil {
		return nil, err
	}
	defer func() { _ = f.Close() }() // read only: nothing to lose
	w := &wordPiece{ids: map[string]int64{}}
	sc := bufio.NewScanner(f)
	var id int64
	for sc.Scan() {
		w.ids[sc.Text()] = id
		id++
	}
	if err := sc.Err(); err != nil {
		return nil, err
	}
	var ok [3]bool
	w.unk, ok[0] = w.ids["[UNK]"]
	w.cls, ok[1] = w.ids["[CLS]"]
	w.sep, ok[2] = w.ids["[SEP]"]
	if !ok[0] || !ok[1] || !ok[2] {
		return nil, fmt.Errorf("%s: no [UNK], [CLS] or [SEP]", path)
	}
	return w, nil
}

// encode gives the ids the model reads for text: [CLS], the pieces, [SEP],
// at most max in all.
func (w *wordPiece) encode(text string, max int) []int64 {
	ids := []int64{w.cls}
	for _, word := range preTokenize(normalize(text)) {
		for _, id := range w.pieces(word) {
			if len(ids) == max-1 {
				return append(ids, w.sep)
			}
			ids = append(ids, id)
		}
	}
	return append(ids, w.sep)
}

func (w *wordPiece) pieces(word string) []int64 {
	if len([]rune(word)) > maxWordRunes {
		return []int64{w.unk}
	}
	var out []int64
	for start := 0; start < len(word); {
		end := len(word)
		found := int64(-1)
		for ; end > start; end-- {
			piece := word[start:end]
			if start > 0 {
				piece = "##" + piece
			}
			if id, ok := w.ids[piece]; ok {
				found = id
				break
			}
		}
		if found < 0 {
			return []int64{w.unk}
		}
		out = append(out, found)
		start = end
	}
	return out
}

// normalize cleans, sets Chinese characters apart, strips accents and
// lowercases, in that order.
func normalize(text string) string {
	var b strings.Builder
	for _, r := range text {
		switch {
		case r == 0 || r == 0xfffd || isControl(r):
		case isSpace(r):
			b.WriteByte(' ')
		case isChinese(r):
			b.WriteByte(' ')
			b.WriteRune(r)
			b.WriteByte(' ')
		default:
			b.WriteRune(r)
		}
	}
	var s strings.Builder
	for _, r := range norm.NFD.String(b.String()) {
		if !unicode.Is(unicode.Mn, r) {
			s.WriteRune(r)
		}
	}
	return strings.ToLower(s.String())
}

// preTokenize splits on spaces and around each punctuation mark.
func preTokenize(text string) []string {
	var words []string
	var cur strings.Builder
	flush := func() {
		if cur.Len() > 0 {
			words = append(words, cur.String())
			cur.Reset()
		}
	}
	for _, r := range text {
		switch {
		case isSpace(r):
			flush()
		case isPunct(r):
			flush()
			words = append(words, string(r))
		default:
			cur.WriteRune(r)
		}
	}
	flush()
	return words
}

func isControl(r rune) bool {
	return r != '\t' && r != '\n' && r != '\r' && unicode.Is(unicode.C, r)
}

func isSpace(r rune) bool { return unicode.IsSpace(r) }

// isPunct is BERT's punctuation: every ASCII mark, $ + < = > ^ ` | ~
// included, and Unicode's.
func isPunct(r rune) bool {
	if r < 128 {
		return (r >= 33 && r <= 47) || (r >= 58 && r <= 64) || (r >= 91 && r <= 96) || (r >= 123 && r <= 126)
	}
	return unicode.IsPunct(r)
}

// isChinese is BERT's CJK ideograph blocks.
func isChinese(r rune) bool {
	return (r >= 0x4E00 && r <= 0x9FFF) || (r >= 0x3400 && r <= 0x4DBF) ||
		(r >= 0x20000 && r <= 0x2A6DF) || (r >= 0x2A700 && r <= 0x2B73F) ||
		(r >= 0x2B740 && r <= 0x2B81F) || (r >= 0x2B820 && r <= 0x2CEAF) ||
		(r >= 0xF900 && r <= 0xFAFF) || (r >= 0x2F800 && r <= 0x2FA1F)
}
