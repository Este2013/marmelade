/// The name to show for a client, from the `X-Marmelade-Client` header it
/// sent: `claude-ai/0.1.0 via marmelade-mcp` reads as "Claude".
///
/// MCP clients name themselves with internal ids (Claude Desktop says
/// `claude-ai`); the well-known ones are given the names people know them
/// by, and anything else is shown as it came, without its version.
String clientDisplayName(String? header) {
  var name = (header ?? '').trim();
  const via = ' via marmelade-mcp';
  if (name.endsWith(via)) name = name.substring(0, name.length - via.length);
  final slash = name.indexOf('/');
  if (slash > 0) name = name.substring(0, slash);
  name = name.trim();
  return switch (name.toLowerCase()) {
    '' => 'Unnamed client',
    'claude-ai' || 'claude desktop' => 'Claude',
    'claude-code' => 'Claude Code',
    'codex-mcp-client' || 'codex' => 'Codex',
    _ => name,
  };
}
