--[[
ltx-talk.lua: a Pandoc Lua filter for writing slides with the ltx-talk
LaTeX class (accessible, tagged PDF presentations) from Markdown or any
other format Pandoc reads. Slides are structured exactly as for Beamer.

Usage:
  pandoc talk.md -t latex -L ltx-talk.lua --template ltx-talk.latex \
    --pdf-engine=lualatex -o talk.pdf

Why "-t latex" and not "-t beamer": Pandoc's Beamer writer builds the frames
itself and always writes \begin{frame}[options]{title}, which ltx-talk
does not accept. So the filter does the Beamer writer's slide work, in
ltx-talk form, and lets the plain LaTeX writer do the rest. The differences
from Beamer it takes care of:
  * frame titles are given with \frametitle inside the frame, not as a
    braced argument to \begin{frame};
  * there is no [fragile] option: frames with verbatim material use the
    frame* environment;
  * frame options are key-values (vertical-alignment = top, auto-break, ...);
  * there are no alertblock/exampleblock environments, only block;
  * columns take no [T] option, only column has a vertical alignment;
  * there is no \note, so speaker notes are dropped.

Requires Pandoc 3.0 or later.
]]

PANDOC_VERSION:must_be_at_least '3.0'

local List = pandoc.List
local stringify = pandoc.utils.stringify

if FORMAT == 'beamer' then
  error('[ltx-talk] use "-t latex" with this filter, not "-t beamer": ' ..
        'the filter builds the ltx-talk frames itself.')
end
-- Only act when writing LaTeX.
if not FORMAT:match 'latex' then
  return {}
end

local function raw_inline(s) return pandoc.RawInline('latex', s) end
local function raw_block(s) return pandoc.RawBlock('latex', s) end

local function warn(msg)
  if pandoc.log and pandoc.log.warn then
    pandoc.log.warn('[ltx-talk] ' .. msg)
  else
    io.stderr:write('[ltx-talk] WARNING ' .. msg .. '\n')
  end
end

-- Write a list of blocks as LaTeX.
local function blocks_to_latex(blocks)
  local out = pandoc.write(pandoc.Pandoc(blocks), 'latex')
  return (out:gsub('%s+$', ''))
end

---------------------------------------------------------------------------
-- Overlays on spans and divs, \alert
---------------------------------------------------------------------------

-- Span/div classes with an ltx-talk command (span) or environment (div).
local overlay_classes = { 'alert', 'only', 'uncover', 'visible', 'invisible' }

local function overlay_spec(attr)
  local spec = attr.attributes.overlay or attr.attributes.onslide
  if spec and spec ~= '' then
    if not spec:match '^<' then spec = '<' .. spec .. '>' end
    return spec
  end
  return ''
end

local function overlay_class(attr)
  for _, c in ipairs(overlay_classes) do
    if attr.classes:includes(c) then return c end
  end
  return nil
end

local function Span(span)
  local cmd = overlay_class(span.attr)
  if not cmd then return nil end
  local spec = overlay_spec(span.attr)
  -- \only, \uncover etc. without an overlay are pointless (except \alert)
  if spec == '' and cmd ~= 'alert' then return nil end
  local result = List{ raw_inline('\\' .. cmd .. spec .. '{') }
  result:extend(span.content)
  result:insert(raw_inline('}'))
  return result
end

local function Div_overlay(div)
  local env = overlay_class(div.attr)
  if not env then return nil end
  local spec = overlay_spec(div.attr)
  if spec == '' and env ~= 'alert' then return nil end
  local result = List{ raw_block('\\begin{' .. env .. 'env}' .. spec) }
  result:extend(div.content)
  result:insert(raw_block('\\end{' .. env .. 'env}'))
  return result
end

---------------------------------------------------------------------------
-- Pauses, incremental lists and raw Beamer code
---------------------------------------------------------------------------

local function is_pause(b)
  return b.t == 'Para' and #b.content == 5
    and b.content[1].t == 'Str' and b.content[1].text == '.'
    and b.content[2].t == 'Space'
    and b.content[3].t == 'Str' and b.content[3].text == '.'
    and b.content[4].t == 'Space'
    and b.content[5].t == 'Str' and b.content[5].text == '.'
end

local function is_list(b)
  return b.t == 'BulletList' or b.t == 'OrderedList'
    or b.t == 'DefinitionList'
end

-- An incremental list: \begin{itemize}[<+->]. Nested lists inherit it.
local function incremental_list(list)
  local tex = blocks_to_latex({list})
  tex = tex:gsub('\\begin{(%a+)}', '\\begin{%1}[<+->]', 1)
  return raw_block(tex)
end

-- Follows the Beamer writer: lists are incremental with -i or inside a
-- div with class "incremental"; a list in a block quote toggles this.
local function incremental(blocks, inc)
  local result = List{}
  for _, b in ipairs(blocks) do
    if is_pause(b) then
      result:insert(raw_block('\\pause'))
    elseif is_list(b) then
      if inc then
        result:insert(incremental_list(b))
      else
        result:insert(b:walk { Blocks = function(bs)
          return incremental(bs, false) end })
      end
    elseif b.t == 'BlockQuote' and #b.content == 1 and is_list(b.content[1]) then
      result:extend(incremental({b.content[1]}, not inc))
    elseif b.t == 'Div' then
      local div_inc = inc
      if b.classes:includes 'incremental' then div_inc = true
      elseif b.classes:includes 'nonincremental' then div_inc = false end
      b.content = incremental(b.content, div_inc)
      result:insert(b)
    else
      result:insert(b)
    end
  end
  return result
end

local function RawBlock(raw)
  if raw.format == 'beamer' then raw.format = 'latex'; return raw end
end
local RawInline = RawBlock

---------------------------------------------------------------------------
-- Columns
---------------------------------------------------------------------------

local align_map = {
  top = 'top', ['top-baseline'] = 'top', center = 'center', bottom = 'bottom',
  T = 'top', t = 'top', c = 'center', b = 'bottom',
}

local function column_width(w)
  if not w or w == '' then return '0.48\\textwidth' end
  local pct = w:match '^([%d%.]+)%%$'
  if pct then
    return tostring(tonumber(pct) / 100) .. '\\textwidth'
  end
  local frac = w:match '^([%d%.]+)$'
  if frac then return frac .. '\\textwidth' end
  return w -- an explicit length such as 5cm
end

local function Div_columns(div)
  if not div.classes:includes 'columns' then return nil end
  local opts = List{}
  local total = div.attributes.totalwidth
  if total then opts:insert('width=' .. total) end
  local default_align = align_map[div.attributes.align or 'top'] or 'top'
  local begin = '\\begin{columns}'
  if #opts > 0 then begin = begin .. '[' .. table.concat(opts, ',') .. ']' end
  local result = List{ raw_block(begin) }
  for _, blk in ipairs(div.content) do
    if blk.t == 'Div' and blk.classes:includes 'column' then
      local align = align_map[blk.attributes.align or ''] or default_align
      result:insert(raw_block('\\begin{column}[vertical-alignment=' .. align ..
        ']{' .. column_width(blk.attributes.width) .. '}'))
      result:extend(blk.content)
      result:insert(raw_block('\\end{column}'))
    elseif blk.t ~= 'Null' then
      result:insert(blk)
    end
  end
  result:insert(raw_block('\\end{columns}'))
  return result
end

---------------------------------------------------------------------------
-- Frames
---------------------------------------------------------------------------

-- Beamer frame options that ltx-talk has no equivalent for.
local unsupported_options = {
  allowdisplaybreaks = true, environment = true, plain = true, s = true,
  shrink = true, squeeze = true, standout = true, noframenumbering = true,
}

-- ltx-talk frame keys that may be given as attributes, e.g. {tag-slides=n}
local talk_frame_keys = {
  ['action-spec'] = true, ['auto-break'] = true,
  ['auto-break-coverage'] = true, name = true, label = true,
  ['supplementary-frame'] = true, ['tag-slides'] = true,
  ['vertical-alignment'] = true,
}

local function has_verbatim(blocks)
  local found = false
  pandoc.Blocks(blocks):walk {
    CodeBlock = function() found = true end,
    Code = function() found = true end,
  }
  return found
end

local function frame_options(attr, title)
  local opts = List{}
  local fragile = false
  local where = title and ('slide "' .. stringify(title) .. '"') or 'a slide'
  for _, c in ipairs(attr.classes) do
    if c == 'fragile' or c == 'containsverbatim' then
      fragile = true
    elseif c == 't' then opts:insert('vertical-alignment=top')
    elseif c == 'c' then opts:insert('vertical-alignment=center')
    elseif c == 'b' then opts:insert('vertical-alignment=bottom')
    elseif c == 'allowframebreaks' then opts:insert('auto-break')
    elseif c == 'supplementary' or c == 'supplementary-frame' then
      opts:insert('supplementary-frame')
    elseif unsupported_options[c] then
      warn('frame option "' .. c .. '" is not supported by ltx-talk; ' ..
           'ignored on ' .. where)
    end
  end
  for k, v in pairs(attr.attributes) do
    if k == 'frameoptions' then
      opts:insert(v)
    elseif k == 'fragile' then
      fragile = true
    elseif k == 'allowframebreaks' then
      -- beamer gives a fraction (e.g. 0.9); ltx-talk a percentage
      opts:insert('auto-break')
      local n = tonumber(v)
      if n then
        if n <= 1 then n = n * 100 end
        opts:insert('auto-break-coverage=' .. n)
      end
    elseif talk_frame_keys[k] then
      if v:match '[,=]' then v = '{' .. v .. '}' end
      opts:insert(k .. '=' .. v)
    elseif unsupported_options[k] then
      warn('frame option "' .. k .. '" is not supported by ltx-talk; ' ..
           'ignored on ' .. where)
    end
  end
  return opts, fragile
end

---------------------------------------------------------------------------
-- Blocks (boxes)
---------------------------------------------------------------------------

-- Set in Pandoc() when the talkthemetcolorbox package is used: it adds
-- alertblock and exampleblock, and an optional [tcolorbox options] argument.
local tcb_theme = false

local block_kinds = {
  block = 'block', alertblock = 'alertblock', exampleblock = 'exampleblock',
}

-- Which environment a heading or div asks for.
local function block_kind(attr)
  local c = attr.classes
  if c:includes 'alertblock' or c:includes 'alert' then return 'alertblock' end
  if c:includes 'exampleblock' or c:includes 'example' then
    return 'exampleblock'
  end
  return 'block'
end

-- \begin{<env>}<overlay>[<options>]{<title>} as a Plain block.
local function block_begin(kind, title, attr)
  local env = kind
  local alert_title = false
  if not tcb_theme and kind ~= 'block' then
    -- plain ltx-talk only has block: alert the title of an alert block
    env = 'block'
    alert_title = (kind == 'alertblock')
  end
  local head = List{ raw_inline('\\begin{' .. env .. '}' .. overlay_spec(attr)) }
  local opts = attr.attributes.options or attr.attributes.tcolorbox
  if tcb_theme and (title == nil or #title == 0) then
    -- the theme's showtitle option would draw an empty title bar
    opts = opts and (opts .. ',notitle') or 'notitle'
  end
  if opts and opts ~= '' then
    if tcb_theme then
      head:insert(raw_inline('[' .. opts .. ']'))
    else
      warn('box options "' .. opts .. '" need the talkthemetcolorbox ' ..
           'package; ignored')
    end
  end
  head:insert(raw_inline('{'))
  if alert_title then head:insert(raw_inline('\\alert{')) end
  head:extend(title or {})
  if alert_title then head:insert(raw_inline('}')) end
  head:insert(raw_inline('}'))
  if attr.identifier ~= '' then
    head:insert(pandoc.Span({}, pandoc.Attr(attr.identifier)))
  end
  return pandoc.Plain(head), env
end

-- A fenced div with class block, alertblock or exampleblock is a box. Its
-- title is the title attribute or a heading at the start of the div.
local function is_box_div(div)
  for _, c in ipairs(div.classes) do
    if block_kinds[c] then return true end
  end
  return false
end

local function Div_box(div)
  if not is_box_div(div) then return nil end
  local content = div.content
  local title = nil
  if div.attributes.title then
    title = pandoc.utils.blocks_to_inlines(
      pandoc.read(div.attributes.title, 'markdown').blocks)
  elseif content[1] and content[1].t == 'Header' then
    title = content[1].content
    content = pandoc.List(content):filter(function() return true end)
    content:remove(1)
  end
  local head, env = block_begin(block_kind(div.attr), title, div.attr)
  local result = List{ head }
  result:extend(content)
  result:insert(raw_block('\\end{' .. env .. '}'))
  return result
end

-- Turn sub-slide-level headings into blocks, as the Beamer writer does.
local function make_blocks(blocks, slide_level)
  local result = List{}
  local open = nil
  for _, b in ipairs(blocks) do
    if b.t == 'Header' and b.level > slide_level then
      if open then result:insert(raw_block('\\end{' .. open .. '}')) end
      local head
      head, open = block_begin(block_kind(b.attr), b.content, b.attr)
      result:insert(head)
    elseif b.t == 'Div' then
      b.content = make_blocks(b.content, slide_level)
      result:insert(b)
    else
      result:insert(b)
    end
  end
  if open then result:insert(raw_block('\\end{' .. open .. '}')) end
  return result
end

local function render_frame(frame, slide_level)
  local content = make_blocks(frame.content, slide_level)
  local opts, fragile = frame_options(frame.attr, frame.title)
  if has_verbatim(content) then fragile = true end
  local env = fragile and 'frame*' or 'frame'
  local head = List{ raw_inline('\\begin{' .. env .. '}') }
  if #opts > 0 then
    head:insert(raw_inline('[' .. table.concat(opts, ',') .. ']'))
  end
  if frame.title and #frame.title > 0 then
    head:insert(raw_inline('\n\\frametitle{'))
    head:extend(frame.title)
    head:insert(raw_inline('}'))
  end
  if frame.attr.identifier ~= '' then
    head:insert(raw_inline('\n'))
    head:insert(pandoc.Span({}, pandoc.Attr(frame.attr.identifier)))
  end
  local blocks = List{ pandoc.Plain(head) }
  blocks:extend(content)
  blocks:insert(raw_block('\\end{' .. env .. '}'))
  -- The class "slide" keeps the Beamer writer from wrapping this in a
  -- frame of its own when it follows a section heading.
  return pandoc.Div(blocks, pandoc.Attr('', {'slide'}))
end

-- Same rule as Pandoc: the slide level is the highest heading level that
-- is directly followed by content other than a heading or rule.
local function get_slide_level(blocks)
  local least = 6
  local function go(bs)
    for i, b in ipairs(bs) do
      local nxt = bs[i + 1]
      if b.t == 'Header' and b.level < least and nxt
         and nxt.t ~= 'Header' and nxt.t ~= 'HorizontalRule' then
        least = b.level
      elseif b.t == 'Div' then
        go(b.content)
      end
    end
  end
  go(blocks)
  return least
end

local function build_frames(blocks, slide_level)
  local out = List{}
  local frame = nil
  local section_title = nil -- title of the last section heading

  local function flush()
    if frame then out:insert(render_frame(frame, slide_level)) end
    frame = nil
  end

  for _, b in ipairs(blocks) do
    if b.t == 'Header' and b.level < slide_level then
      flush()
      out:insert(b)
      section_title = b
    elseif b.t == 'Header' and b.level == slide_level then
      flush()
      frame = { title = b.content, attr = b.attr, content = List{} }
      section_title = nil
    elseif b.t == 'HorizontalRule' then
      flush()
      frame = { title = nil, attr = pandoc.Attr(), content = List{} }
      section_title = nil
    else
      if not frame then
        -- content outside a slide: Pandoc puts content that follows a
        -- section heading on a frame with the section's title.
        if section_title then
          frame = { title = section_title.content,
                    attr = pandoc.Attr(), content = List{} }
          section_title = nil
        else
          frame = { title = nil, attr = pandoc.Attr(), content = List{} }
        end
      end
      frame.content:insert(b)
    end
  end
  flush()
  return out
end

---------------------------------------------------------------------------
-- Metadata: map Beamer-style variables to ltx-talk class options
---------------------------------------------------------------------------

local function add_classoption(meta, opt)
  local opts = meta.classoption
  if opts == nil then
    opts = List{}
  elseif pandoc.utils.type(opts) ~= 'List' then
    opts = List{ opts }
  end
  opts:insert(pandoc.MetaString(opt))
  meta.classoption = opts
end

local aspect_ratios = {
  ['1610'] = '16:10', ['169'] = '16:9', ['149'] = '14:9', ['141'] = '1.41:1',
  ['54'] = '5:4', ['43'] = '4:3', ['32'] = '3:2',
}

local function Meta(meta)
  if meta.aspectratio then
    local r = stringify(meta.aspectratio)
    local ratio = aspect_ratios[r] or r
    if ratio:match '^%d+:%d+$' then
      add_classoption(meta, 'aspect-ratio=' .. ratio)
    else
      warn('aspectratio "' .. r .. '" is not supported by ltx-talk')
    end
  end
  if meta.handout then
    add_classoption(meta, 'mode=handout')
  end
  return meta
end

---------------------------------------------------------------------------
-- Main
---------------------------------------------------------------------------

-- The theme is used when the metadata sets tcolorbox-theme (the template
-- then loads it with those options) or header-includes loads it.
local function uses_tcolorbox_theme(meta)
  local theme = meta['tcolorbox-theme']
  if theme ~= nil and theme ~= false then
    local opts = List{}
    if pandoc.utils.type(theme) == 'List' then
      for _, o in ipairs(theme) do opts:insert(stringify(o)) end
    elseif type(theme) ~= 'boolean' then
      opts:insert(stringify(theme))
    end
    meta['tcolorbox-theme-load'] = true
    meta['tcolorbox-theme-options'] = pandoc.MetaString(table.concat(opts, ','))
    return true
  end
  local found = false
  local function check(r)
    if r.text:match 'talkthemetcolorbox' then found = true end
  end
  local hi = meta['header-includes']
  if hi then
    local items = pandoc.utils.type(hi) == 'List' and hi or { hi }
    for _, item in ipairs(items) do
      local t = pandoc.utils.type(item)
      if t == 'string' then
        if item:match 'talkthemetcolorbox' then found = true end
      elseif t == 'Inlines' or t == 'Blocks' then
        item:walk { RawBlock = check, RawInline = check }
      end
    end
  end
  return found
end

function Pandoc(doc)
  -- Speaker notes: ltx-talk has no \note, so they are dropped.
  doc = doc:walk {
    Div = function(div)
      if div.classes:includes 'notes' then return {} end
    end,
  }
  local meta = doc.meta
  tcb_theme = uses_tcolorbox_theme(meta)
  -- Boxes, then overlay spans and divs.
  doc = doc:walk { Div = Div_box }
  doc = doc:walk { Span = Span, Div = Div_overlay }
  doc = doc:walk { Div = Div_columns }
  doc = doc:walk { RawBlock = RawBlock, RawInline = RawInline }
  doc.blocks = incremental(doc.blocks, PANDOC_WRITER_OPTIONS.incremental)

  local slide_level = PANDOC_WRITER_OPTIONS.slide_level
  if slide_level == nil then
    slide_level = get_slide_level(doc.blocks)
  end
  doc.blocks = build_frames(doc.blocks, slide_level)
  doc.meta = Meta(meta)
  return doc
end
