{ pkgs }:

let
  # MongoDB's mdbr-leaf-ir (Apache-2.0), at the repository's revision of
  # 2026-12-12: a 23M-parameter MiniLM distilled for retrieval, which beats
  # bge-small on BEIR (53.6 to 51.7) at the same size. Its int8 ONNX graph
  # (23 MB) does the pooling, the 768-wide projection and the normalising
  # itself; vocab.txt is its WordPiece vocabulary. The graph keeps its
  # weights in a file beside it, which ONNX Runtime finds by name in the same
  # folder, so the three are copied into one rather than linked.
  rev = "4262131b32c3182bd06e67e92ae69d7bd66e0c5c";
  fetch =
    file: hash:
    pkgs.fetchurl {
      url = "https://huggingface.co/MongoDB/mdbr-leaf-ir/resolve/${rev}/${file}";
      inherit hash;
    };
  model = pkgs.runCommand "mdbr-leaf-ir-int8" { } ''
    mkdir $out
    cp ${fetch "onnx/model_quantized.onnx" "sha256-jAjLTswAutchsReoVzjFN865uFs+7cUtnGkG/dqlVxg="} $out/model_quantized.onnx
    cp ${fetch "onnx/model_quantized.onnx_data" "sha256-536pahJCMOI+W6yOJsP/5UEBVJc9hjVnP6AiCwbBP4s="} $out/model_quantized.onnx_data
    cp ${fetch "vocab.txt" "sha256-B+ztN1zsFE0nyQAkHz4zlHjeyVj5L928VR8pXJkgOKM="} $out/vocab.txt
  '';
  # The Go binding asks ONNX Runtime for the C API version its header
  # declares: v1.31.0's, 26, which this ONNX Runtime (1.27) serves; v1.32.0
  # asks for 28. Raise the binding with ONNX Runtime, not past it: the
  # embedder's test fails at once if the two part.
  ort = "${pkgs.onnxruntime}/lib/libonnxruntime${pkgs.stdenv.hostPlatform.extensions.sharedLibrary}";
in
pkgs.buildGoModule {
  pname = "tmux-pane-search";
  version = "0.1.0";
  src = ./.;
  vendorHash = "sha256-XzxwUiQA01ETNe7tD5+Wqt0P1I1pcYf8fBUjEuRigP4=";
  ldflags = [
    "-X main.modelDir=${model}"
    "-X main.ortLibrary=${ort}"
  ];
  # The tests embed with the model and hold it to the reference: without it
  # they fail rather than skip.
  preCheck = ''
    export TMUX_PANE_SEARCH_MODEL=${model} TMUX_PANE_SEARCH_ORT=${ort} TMUX_PANE_SEARCH_REQUIRE_MODEL=1
  '';
  passthru = { inherit model; };
  meta.mainProgram = "tmux-pane-search";
}
