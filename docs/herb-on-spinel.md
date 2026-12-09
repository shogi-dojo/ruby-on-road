# Herb on Spinel

[Herb](https://herb-tools.dev) (gem `herb` 0.11.3) is an HTML-aware ERB toolchain: a
parser written in C, a Ruby compiler (`Herb::Engine`) that turns a template into Ruby
source, and a linter, formatter and language server on top. Tried on 2026-12-09 with
Spinel master `b0c011c47`, macOS arm64.

## Herb itself does not compile

`require "herb"` under `spinel --strict-require` stops at once:

    herb.rb:122: cannot load such file -- prism (require "prism")

Herb loads two C extensions, its own parser (`herb/herb`) and Prism. Spinel takes C
extensions only when they are compiled from source against its restricted C API
(`docs/limitations.md` in Spinel), and Herb's extension builds Ruby AST objects through
much of CRuby's API. Porting it would be a project of its own, and it would buy nothing
for rendering: `Herb::Engine` produces Ruby source, and running that source at run time
needs `eval`, which an AOT binary does not have.

## Herb's compiler works at build time

The useful split is the one `bin/road-views` already makes: compile on CRuby, run the
generated Ruby natively. `Herb::Engine.new(erb, escape: true, escapefunc: "Road.h",
attrfunc: "Road.h", jsfunc: "Road.h", cssfunc: "Road.h").src`, wrapped in a
`def self.page(...)`, compiles with Spinel, and the native output equals CRuby's byte for
byte (loops, raw `<%==`, attributes, a `<script>` body). What Herb adds over Road's own
compiler (`lib/road/template.rb`):

- **HTML-aware errors at build time.** A template with an unclosed or mismatched tag
  fails to compile with the line and column (`OmittedClosingTagError` for
  `<div><p>unclosed</div>`), so a broken page never ships.
- **Escaping by context.** Herb knows whether an expression sits in text, an attribute,
  a `<script>` or a `<style>`, and calls a different function for each. Road would need
  `Road.attr`, `Road.js` (JSON-encode) and `Road.css` to use that properly. Today
  `Road.h` everywhere is safe in text and quoted attributes, not inside `<script>`.
- **The editor tooling**: the linter, formatter and language server read the same
  templates.

The cost: `bin/road-views` would need the `herb` gem, a C extension, on the build
machine (CRuby only; the compiled app does not). Road's compiler would keep its
additions on top: the `<%# locals: (...) %>` signature, `<%= yield %>` for layouts, and
one method per file.

## Recommendation

Use Herb as `bin/road-views`'s parser and code generator when the gem is present, and
keep `lib/road/template.rb` as the dependency-free fallback with the same output
contract. The first step is adding `Road.attr`, `Road.js` and `Road.css`, with a parity
probe, so the context-aware escaping is correct rather than `Road.h` everywhere.
