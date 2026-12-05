# The lefthook hooks this repository enables. The dev shell installs them as
# its git hooks (lefthook.nix). claude-format, which runs a repository's
# formatters after each edit, finds their tools on claude's PATH through the
# claude flake's own hooks, the same set as these: keep the two alike.
{
  format-go.enable = true;
  lint-go.enable = true;
  format-nix.enable = true;
  lint-nix.enable = true;
  format-shell.enable = true;
  lint-shell.enable = true;
  format-toml.enable = true;
  format-yaml.enable = true;
  security-gitleaks.enable = true;
  auto-commit.enable = true;
}
