# ltx-talk.lua: Pandoc slides for the ltx-talk class

`ltx-talk.lua` is a Pandoc Lua filter and `ltx-talk.latex` a matching template.
Together they turn Markdown (or anything Pandoc reads) into slides for
[ltx-talk](https://ctan.org/pkg/ltx-talk), the class for tagged, accessible
PDF presentations. You structure the slides exactly as you would for Beamer.

## Usage

    pandoc talk.md -t latex -L ltx-talk.lua --template ltx-talk.latex \
      --pdf-engine=lualatex -o talk.pdf

Use `-t latex`, **not** `-t beamer`. Pandoc's Beamer writer builds every frame
itself as `\begin{frame}[options]{title}`, and a filter can't change that
afterwards. So the filter does the Beamer writer's slide work in ltx-talk's
form, and the LaTeX writer does everything else. If you pass `-t beamer` the
filter stops with an error that says so.

Requirements: Pandoc 3.0 or later (tested with 3.1.3 and 3.9), and a TeX Live
recent enough for ltx-talk (tested with TeX Live 2026, ltx-talk 0.6.16, with
LuaLaTeX and pdfLaTeX).

## Producing .tex to use in your own slides

To get just the frames, as LaTeX you `\input` into your own ltx-talk
document, leave out `-s` and the template. The filter works the same either
way: it changes the document before Pandoc writes it, and the template is
only used for a standalone file. The defaults file `ltx-talk-body.yaml` sets
this up:

    pandoc -d ltx-talk-body.yaml talk.md -o talk-body.tex

which is the same as

    pandoc talk.md -t latex -L ltx-talk.lua -M tcolorbox-theme=true -o talk-body.tex

`talk-body.tex` starts with the first `\section` or `\begin{frame}`, and has
no preamble, `\begin{document}` or title. In your own file:

```latex
% in the preamble, after your other packages:
\usepackage{ltx-talk-pandoc}
...
\begin{document}
...  % your title frame, overview, etc.
\input{talk-body}
\end{document}
```

`ltx-talk-pandoc.sty` (put it next to your .tex file) defines what Pandoc's
output uses and a standalone file would get from the template: `\tightlist`,
`\pandocbounded` for images, the `Shaded`/`Highlighting` environments and
token macros for code, `\st` for strikeout, table packages, and the
citeproc environment. It only adds definitions that are missing, so it
works alongside packages your preamble already loads.

Notes for this way of working:

- The YAML metadata (`title`, `author`, `aspectratio`, ...) is not used:
  your own .tex file sets these.
- `tcolorbox-theme: true` in the defaults file tells the filter your
  preamble loads talkthemetcolorbox, so alert and example boxes become
  `alertblock` and `exampleblock`. Set it to `false` for a document that
  doesn't load the theme, or those environments won't exist.
- Code highlighting uses Pandoc's default style. For another style,
  replace the last part of `ltx-talk-pandoc.sty` with the output of
  `pandoc --syntax-highlighting=tango -t latex -s --template=highlighting.latex code.md`
  (any file with a code block; older Pandoc versions call the option `--highlight-style`).
- Citations work with `--citeproc --bibliography refs.bib`; put a
  `## References` slide with a `::: {#refs}` div where the list should go.

## How Beamer conventions are mapped

| Pandoc/Beamer input | Output for ltx-talk |
|---|---|
| Slide-level heading, `---` rule | `\begin{frame}` + `\frametitle{...}` inside the frame |
| Slide with code (or `{.fragile}`) | `frame*` environment (ltx-talk has no `[fragile]`) |
| `{.t}` `{.c}` `{.b}` | `vertical-alignment=top/center/bottom` |
| `{.allowframebreaks}` | `auto-break` (`allowframebreaks=0.9` also gives `auto-break-coverage=90`) |
| `label=`, `frameoptions=` | passed through |
| ltx-talk keys as attributes, e.g. `tag-slides="1,n"`, `name=`, `action-spec=` | passed through |
| `{.supplementary}` | `supplementary-frame` |
| `plain`, `shrink`, `standout`, `squeeze`, `noframenumbering`, ... | dropped, with a warning |
| Heading below slide level | a box: see [Boxes](#boxes) |
| Heading above slide level | `\section` etc. (ltx-talk makes no section slides) |
| Content right after a section heading | a frame with the section's title, as Pandoc does for Beamer |
| `. . .` | `\pause` |
| `-i`, `::: incremental`, list in a block quote | `\begin{itemize}[<+->]` etc. |
| `::: columns` / `::: column` | ltx-talk `columns`/`column`; `width`, `align` and `totalwidth` honoured |
| `::: notes` | dropped (ltx-talk has no `\note`) |
| `[text]{.alert}` | `\alert{text}` |
| `[text]{.only overlay="2-"}` (also `uncover`, `visible`, `invisible`, `alert`) | `\only<2->{text}`; on a div, `onlyenv` etc. `onslide=` works as well as `overlay=` |
| `` ```{=beamer} `` raw code | passed through as LaTeX |

## Boxes

A box is either a heading below the slide level (as in Pandoc's Beamer
output) or a fenced div with class `block`, `alertblock` or `exampleblock`.
A div takes its title from a `title` attribute or from a heading at its
start, and can sit anywhere, for example inside a column.

```markdown
### Definition {.alert}           <- or .example; nothing for a plain block
Box text.

::: {.exampleblock title="An *example*"}
Box text.
:::

::: {.alertblock overlay="2-" options="colbacktitle=violet"}
#### Shown from slide 2, in violet
Box text.
:::
```

`overlay="2-"` (or `onslide=`) gives `\begin{block}<2->`.

**With the talkthemetcolorbox theme**, boxes become the theme's tcolorbox
`block`, `alertblock` and `exampleblock`, and `options="..."` passes
tcolorbox keys to the box (`\begin{alertblock}[colbacktitle=violet]{...}`).
Load the theme in the metadata and the template loads it for you:

```yaml
tcolorbox-theme: [shadow, rounded, shaded, showtitle, titlepage, blocks]
```

(`tcolorbox-theme: true` loads it with no options.) Loading it yourself
through `header-includes` also works: the filter notices it. A box with no
title gets `notitle`, so `showtitle` doesn't draw an empty title bar. The
theme's `titlepage` option styles the `\maketitle` page that the template
makes from `title`, `author`, `institute` and `date`.

**Without the theme**, ltx-talk has only `block`: an alert box becomes a
block with an alerted title, an example box a plain block, and `options` is
ignored with a warning.

## Template variables

- `title`, `subtitle`, `author` (list), `institute`, `date`, plus `shorttitle`,
  `shortauthor` etc. for ltx-talk's short versions.
- `aspectratio: 43` (Beamer style) becomes `aspect-ratio=4:3`; `handout: true`
  becomes `mode=handout`. Any other class option: `classoption`.
- `document-metadata`: keys for `\DocumentMetadata`. The default is
  `tagging=on` plus `lang` if set, e.g. `-V document-metadata="tagging=on, pdfstandard=UA-2"`.
- `toc: true` adds a contents frame. Usual Pandoc variables (`fontsize`,
  `mainfont`, `header-includes`, `colorlinks`, `numbersections`, ...) work.
- Beamer theme variables (`theme`, `colortheme`, ...) are ignored.

## Known limits

- A footnote's text shows on every slide of its frame, not only from its
  pause onward as with Beamer.
- ltx-talk switches overlays off in frames with `auto-break`.
- The `ltx-talk` class itself is experimental, so its interface may change.
