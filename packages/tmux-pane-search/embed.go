package main

import (
	"fmt"
	"path/filepath"

	ort "github.com/yalue/onnxruntime_go"
)

// The embedding model: MongoDB's mdbr-leaf-ir, int8 (default.nix pins it), a
// 23M-parameter MiniLM whose ONNX graph does the mean pooling, the 768-wide
// projection and the normalising itself, so its sentence_embedding output is
// a unit vector and a dot product is the cosine. Queries take the prompt it
// was trained with; documents take none.
const (
	modelFile   = "model_quantized.onnx"
	vocabFile   = "vocab.txt"
	queryPrompt = "Represent this sentence for searching relevant passages: "
	maxTokens   = 512
	dims        = 768
)

// embedder runs the model in this process, on the calling thread: one
// intra-op thread with spinning off, so the model costs no CPU between calls
// (ONNX Runtime's default spin-wait burned more than a second of CPU per
// query on this kind of laptop). ONNX Runtime runs a
// session from several threads at once, so the query handler and the indexer
// share one.
type embedder struct {
	wp      *wordPiece
	session *ort.DynamicAdvancedSession
}

func newEmbedder(dir, library string) (*embedder, error) {
	wp, err := loadWordPiece(filepath.Join(dir, vocabFile))
	if err != nil {
		return nil, err
	}
	ort.SetSharedLibraryPath(library)
	if err := ort.InitializeEnvironment(); err != nil {
		return nil, fmt.Errorf("onnxruntime %s: %w", library, err)
	}
	opts, err := ort.NewSessionOptions()
	if err != nil {
		return nil, err
	}
	defer func() { _ = opts.Destroy() }()
	for _, set := range []func() error{
		func() error { return opts.SetIntraOpNumThreads(1) },
		func() error { return opts.SetInterOpNumThreads(1) },
		func() error { return opts.AddSessionConfigEntry("session.intra_op.allow_spinning", "0") },
		func() error { return opts.AddSessionConfigEntry("session.inter_op.allow_spinning", "0") },
	} {
		if err := set(); err != nil {
			return nil, err
		}
	}
	session, err := ort.NewDynamicAdvancedSession(filepath.Join(dir, modelFile),
		[]string{"input_ids", "attention_mask", "token_type_ids"},
		[]string{"sentence_embedding"}, opts)
	if err != nil {
		return nil, fmt.Errorf("%s: %w", modelFile, err)
	}
	return &embedder{wp: wp, session: session}, nil
}

// embed gives one unit vector per text, the texts padded to the longest.
func (e *embedder) embed(texts []string) ([][]float32, error) {
	if len(texts) == 0 {
		return nil, nil
	}
	enc := make([][]int64, len(texts))
	width := 0
	for i, t := range texts {
		enc[i] = e.wp.encode(t, maxTokens)
		width = max(width, len(enc[i]))
	}
	n := len(texts) * width
	ids, mask, types := make([]int64, n), make([]int64, n), make([]int64, n)
	for i, row := range enc {
		for j, id := range row {
			ids[i*width+j] = id
			mask[i*width+j] = 1
		}
	}
	shape := ort.NewShape(int64(len(texts)), int64(width))
	inputs := make([]ort.Value, 0, 3)
	defer func() {
		for _, v := range inputs {
			_ = v.Destroy()
		}
	}()
	for _, data := range [][]int64{ids, mask, types} {
		t, err := ort.NewTensor(shape, data)
		if err != nil {
			return nil, err
		}
		inputs = append(inputs, t)
	}
	outputs := []ort.Value{nil}
	if err := e.session.Run(inputs, outputs); err != nil {
		return nil, err
	}
	defer func() { _ = outputs[0].Destroy() }()
	out, ok := outputs[0].(*ort.Tensor[float32])
	if !ok {
		return nil, fmt.Errorf("sentence_embedding is %T, not float32", outputs[0])
	}
	data := out.GetData()
	if len(data) != len(texts)*dims {
		return nil, fmt.Errorf("sentence_embedding has %d values for %d texts", len(data), len(texts))
	}
	vecs := make([][]float32, len(texts))
	for i := range vecs {
		vecs[i] = append([]float32(nil), data[i*dims:(i+1)*dims]...)
	}
	return vecs, nil
}

// embedQuery embeds a query with the model's query prompt.
func (e *embedder) embedQuery(q string) ([]float32, error) {
	v, err := e.embed([]string{queryPrompt + q})
	if err != nil {
		return nil, err
	}
	return v[0], nil
}

func dot(a, b []float32) float32 {
	var s float32
	for i := range a {
		s += a[i] * b[i]
	}
	return s
}
