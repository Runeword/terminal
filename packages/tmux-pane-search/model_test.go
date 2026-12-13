package main

import (
	"encoding/json"
	"math"
	"os"
	"runtime"
	"slices"
	"testing"
)

// reference is what Hugging Face's tokenizers and ONNX Runtime from Python
// gave for the pinned model (testdata/reference.json): token ids for awkward
// texts, and the similarities of the model card's example queries and
// documents through the int8 model.
type reference struct {
	Cases []struct {
		Text string  `json:"text"`
		IDs  []int64 `json:"ids"`
	} `json:"cases"`
	Similarities [][]float64 `json:"similarities"`
}

func loadReference(t *testing.T) reference {
	t.Helper()
	data, err := os.ReadFile("testdata/reference.json")
	if err != nil {
		t.Fatal(err)
	}
	var ref reference
	if err := json.Unmarshal(data, &ref); err != nil {
		t.Fatal(err)
	}
	return ref
}

// modelPaths gives the model's directory and ONNX Runtime's library: the
// build's (default.nix) or the environment's. The Nix check sets
// TMUX_PANE_SEARCH_REQUIRE_MODEL, so that it fails rather than skips without
// them.
func modelPaths(t *testing.T) (string, string) {
	t.Helper()
	dir, lib := modelDir, ortLibrary
	if v := os.Getenv("TMUX_PANE_SEARCH_MODEL"); v != "" {
		dir = v
	}
	if v := os.Getenv("TMUX_PANE_SEARCH_ORT"); v != "" {
		lib = v
	}
	if dir == "" || lib == "" {
		if os.Getenv("TMUX_PANE_SEARCH_REQUIRE_MODEL") != "" {
			t.Fatal("no model: set TMUX_PANE_SEARCH_MODEL and TMUX_PANE_SEARCH_ORT")
		}
		t.Skip("no model: set TMUX_PANE_SEARCH_MODEL and TMUX_PANE_SEARCH_ORT")
	}
	return dir, lib
}

var sharedEmbedder *embedder

func testEmbedder(t *testing.T) *embedder {
	t.Helper()
	if sharedEmbedder != nil {
		return sharedEmbedder
	}
	dir, lib := modelPaths(t)
	e, err := newEmbedder(dir, lib)
	if err != nil {
		t.Fatal(err)
	}
	sharedEmbedder = e
	return e
}

func TestWordPieceMatchesReference(t *testing.T) {
	dir, _ := modelPaths(t)
	wp, err := loadWordPiece(dir + "/" + vocabFile)
	if err != nil {
		t.Fatal(err)
	}
	for _, c := range loadReference(t).Cases {
		t.Run(c.Text, func(t *testing.T) {
			if got := wp.encode(c.Text, maxTokens); !slices.Equal(got, c.IDs) {
				t.Errorf("encode(%q)\n got  %v\n want %v", c.Text, got, c.IDs)
			}
		})
	}
}

func TestWordPieceTruncates(t *testing.T) {
	dir, _ := modelPaths(t)
	wp, err := loadWordPiece(dir + "/" + vocabFile)
	if err != nil {
		t.Fatal(err)
	}
	long := ""
	for range 600 {
		long += "word "
	}
	ids := wp.encode(long, maxTokens)
	if len(ids) != maxTokens || ids[0] != wp.cls || ids[len(ids)-1] != wp.sep {
		t.Errorf("a 600-word text gave %d ids, first %d, last %d; want %d, [CLS] first, [SEP] last", len(ids), ids[0], ids[len(ids)-1], maxTokens)
	}
}

func TestEmbedderMatchesReference(t *testing.T) {
	e := testEmbedder(t)
	queries := []string{"What is machine learning?", "How does neural network training work?"}
	docs := []string{
		"Machine learning is a subset of artificial intelligence that focuses on algorithms that can learn from data.",
		"Neural networks are trained through backpropagation, adjusting weights to minimize prediction errors.",
	}
	// The int8 model quantizes its activations over each batch, so a vector
	// depends a little on what it was batched with: the queries go in as one
	// batch and the documents as another, as the reference ran them.
	dv, err := e.embed(docs)
	if err != nil {
		t.Fatal(err)
	}
	qv, err := e.embed([]string{queryPrompt + queries[0], queryPrompt + queries[1]})
	if err != nil {
		t.Fatal(err)
	}
	want := loadReference(t).Similarities
	// ONNX Runtime's int8 kernels differ by CPU: amd64 matches the reference
	// within 2e-3 (Linux CI), while arm64 (macOS CI, Apple Silicon) came out
	// up to 0.005 off (0.5559 for 0.5607), each query still nearest its own
	// document, as the order check below asks.
	tolerance := 2e-3
	if runtime.GOARCH != "amd64" {
		tolerance = 1e-2
	}
	for i := range queries {
		if n := math.Sqrt(float64(dot(qv[i], qv[i]))); math.Abs(n-1) > 1e-3 {
			t.Errorf("query %d has norm %.4f, want 1", i, n)
		}
		for j := range docs {
			if got := float64(dot(qv[i], dv[j])); math.Abs(got-want[i][j]) > tolerance {
				t.Errorf("similarity of query %d and document %d is %.4f, want %.4f", i, j, got, want[i][j])
			}
		}
	}
	// Alone, as a search embeds its query, a query keeps the order: each
	// query is nearest its own document.
	for i, q := range queries {
		v, err := e.embedQuery(q)
		if err != nil {
			t.Fatal(err)
		}
		if dot(v, dv[i]) <= dot(v, dv[1-i]) {
			t.Errorf("query %d alone is nearer document %d than its own", i, 1-i)
		}
	}
}
