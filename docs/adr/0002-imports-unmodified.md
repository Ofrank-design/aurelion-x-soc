# ADR-0002: Upstream IP imported unmodified under ip/
Status: accepted. Each ip/<name>/ has PROVENANCE.md (commit hash). Integration happens in rtl/ via wrappers, not by editing upstream copies, so upstream fixes can be diffed in.
