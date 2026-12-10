-- The classes of the reveal.js slides, for the Beamer handout of the same
-- source, with beamerthememslides.sty. Each slide in its last state: all its
-- fragments shown, and the top layer of its stacks, or one page per layer for
-- stacks of class `handout-layers`.

if not quarto.doc.is_format("beamer") then
  return {}
end

local function latex(text)
  return pandoc.RawInline("latex", text)
end

local function latex_block(text)
  return pandoc.RawBlock("latex", text)
end

-- Colours of the classes of mslides.scss.
local COLOURS = {
  signal = "signal",
  noise = "noise",
  mixed = "mixed",
  cov = "cov",
  covfour = "covfour",
  noisealpha = "noisealpha",
  extension = "extension",
}

local BADGES = {
  contribution = { "\\badgefilled", "accent" },
  finite = { "\\badge", "secondary" },
  model = { "\\badge", "warning" },
  free = { "\\badge", "muted" },
}

local CALLOUTS = {
  ["callout-important"] = "important",
  ["callout-note"] = "note",
  ["callout-tip"] = "tip",
  ["callout-warning"] = "warning",
}

-- Bold text keeps the colour of the span around it.
local function plain_bold(inlines)
  return pandoc.Inlines(inlines):walk({
    Strong = function(el)
      return pandoc.Inlines({ latex("\\textsb{") }) .. el.content .. pandoc.Inlines({ latex("}") })
    end,
  })
end

local function wrap(open, inlines, close)
  return pandoc.Inlines({ latex(open) }) .. inlines .. pandoc.Inlines({ latex(close) })
end

-- `color: #rrggbb` of a style attribute.
local function style_colour(el)
  local style = el.attributes.style
  return style and style:match("color:%s*#(%x%x%x%x%x%x)")
end

local inline_filter = {
  -- Line breaks written as HTML in table cells.
  RawInline = function(el)
    if el.format == "html" and el.text:match("^<br%s*/?>$") then
      return pandoc.LineBreak()
    end
  end,
  Span = function(el)
    -- A symbol between two cells of a table, at the right end of the first.
    if el.classes:includes("between") then
      return wrap("\\hspace{0pt plus 1filll}", el.content, "")
    end
    for class, badge in pairs(BADGES) do
      if el.classes:includes(class) and el.classes:includes("badge") then
        return wrap(badge[1] .. "{" .. badge[2] .. "}{", el.content, "}")
      end
    end
    for class, colour in pairs(COLOURS) do
      if el.classes:includes(class) then
        return wrap("\\textcolor{" .. colour .. "}{", plain_bold(el.content), "}")
      end
    end
    if el.classes:includes("small") then
      return wrap("{\\small\\color{muted}", el.content, "}")
    end
    if el.classes:includes("figcap") then
      return wrap("{\\small\\color{muted}", el.content, "}")
    end
    if el.classes:includes("c0-box") or el.classes:includes("c0-built") or el.classes:includes("done") then
      return wrap("\\cbox{", el.content, "}")
    end
    local hex = style_colour(el)
    if hex then
      return wrap("\\textcolor[HTML]{" .. hex:upper() .. "}{", plain_bold(el.content), "}")
    end
    return nil
  end,
  Strong = function(el)
    return wrap("\\strongtext{", el.content, "}")
  end,
  Emph = function(el)
    local has_strong = false
    for _, inline in ipairs(el.content) do
      if inline.t == "Strong" then
        has_strong = true
      end
    end
    if not has_strong then
      return nil
    end
    return pandoc.Emph(el.content:walk({
      Strong = function(strong)
        return wrap("\\strongemtext{", strong.content, "}")
      end,
    }))
  end,
}

-- Inlines or blocks, one or several, as a list of inlines or of blocks.
local function as_inlines(x)
  local t = pandoc.utils.type(x)
  if t == "Inlines" then return x end
  if t == "Inline" then return pandoc.Inlines({ x }) end
  if t == "Blocks" then return pandoc.utils.blocks_to_inlines(x) end
  if t == "Block" then return pandoc.utils.blocks_to_inlines({ x }) end
  return pandoc.Inlines({})
end

local function as_blocks(x)
  local t = pandoc.utils.type(x)
  if t == "Blocks" then return x end
  if t == "Block" then return pandoc.Blocks({ x }) end
  return pandoc.Blocks({})
end

-- Quarto's callout nodes: a box in the colour of their type.
local function quarto_callout(el)
  local colour = CALLOUTS["callout-" .. tostring(el.type)]
  if colour == nil then
    return nil
  end
  local blocks = pandoc.Blocks({})
  blocks:insert(pandoc.Plain(wrap("\\begin{resultbox}{" .. colour .. "}{", as_inlines(el.title), "}")))
  blocks:extend(as_blocks(el.content))
  blocks:insert(latex_block("\\end{resultbox}"))
  return blocks
end

local block_filter = {
  -- Every table sized to its content, as on the slides; a table whose rows
  -- are too long for one line fills the line, in the proportions of its
  -- source, and wraps.
  Table = function(el)
    local longest = 0
    local function measure(rows)
      for _, row in ipairs(rows) do
        local length = 0
        for _, cell in ipairs(row.cells) do
          length = length + utf8.len(pandoc.utils.stringify(cell.contents))
        end
        longest = math.max(longest, length)
      end
    end
    measure(el.head.rows)
    for _, body in ipairs(el.bodies) do
      measure(body.body)
    end
    if longest > 110 then
      local total = 0
      for _, spec in ipairs(el.colspecs) do
        total = total + (spec[2] ~= pandoc.ColWidthDefault and spec[2] or 0)
      end
      if total > 0 then
        for i, spec in ipairs(el.colspecs) do
          el.colspecs[i] = { spec[1], spec[2] / total }
        end
      end
      return el
    end
    for i, spec in ipairs(el.colspecs) do
      el.colspecs[i] = { spec[1], pandoc.ColWidthDefault }
    end
    return el
  end,
  Div = function(el)
    -- Columns centred vertically against each other, as on the slides.
    if el.classes:includes("columns") then
      el.attributes.align = "center"
      return el
    end
    -- A stack whose layers each show something of their own: one page per
    -- layer.
    if el.classes:includes("r-stack") and el.classes:includes("handout-layers") then
      local blocks = pandoc.Blocks({})
      for i, block in ipairs(el.content) do
        blocks:insert(latex_block("\\only<" .. i .. "| handout:" .. i .. ">{%"))
        blocks:insert(block)
        blocks:insert(latex_block("}"))
      end
      return blocks
    end
    -- A stack shows its last layer, the one on top at the end of the slide.
    if el.classes:includes("r-stack") then
      local last
      for _, block in ipairs(el.content) do
        last = block
      end
      return last
    end
    if el.classes:includes("centered") or el.attributes.style == "text-align: center;" then
      local centred = pandoc.Blocks({ latex_block("\\begin{center}") }) .. el.content .. pandoc.Blocks({ latex_block("\\end{center}") })
      -- A centred column stays a column.
      if el.classes:includes("column") then
        el.content = centred
        el.attributes.style = nil
        return el
      end
      return centred
    end
    if el.classes:includes("small") then
      return pandoc.Blocks({ latex_block("{\\small\\color{muted}") }) .. el.content .. pandoc.Blocks({ latex_block("}") })
    end
    return nil
  end,
}

-- Slides as frames: a centred line for `.center` slides, frames broken over
-- pages for `.scrollable` ones, and the appendix numbering of uncounted ones.
local function frames(doc)
  local blocks = pandoc.Blocks({})
  for _, block in ipairs(doc.blocks) do
    if block.t == "Header" and block.level == 2 and block.classes:includes("center") then
      blocks:insert(pandoc.Header(3, {}, pandoc.Attr(block.identifier)))
      blocks:insert(pandoc.Plain(wrap("\\centredline{", block.content, "}")))
    elseif block.t == "Header" and block.level == 3 then
      if block.classes:includes("scrollable") then
        block.classes:insert("allowframebreaks")
      end
      blocks:insert(block)
      if block.attributes.visibility == "uncounted" then
        blocks:insert(latex_block("\\appendixframe"))
      end
    else
      blocks:insert(block)
    end
  end
  doc.blocks = blocks
  return doc
end

-- The logos of the subtitle centred on one line, as on the title slide.
local function centred_images(meta)
  if meta.subtitle == nil then
    return nil
  end
  local function centre(el)
    return wrap("$\\vcenter{\\hbox{", pandoc.Inlines({ el }), "}}$")
  end
  meta.subtitle = pandoc.Inlines(meta.subtitle):walk({
    Link = function(el)
      if #el.content == 1 and el.content[1].t == "Image" then
        return centre(el)
      end
    end,
  })
  return meta
end

return {
  { Meta = centred_images },
  { Div = block_filter.Div, Table = block_filter.Table, Callout = quarto_callout },
  inline_filter,
  { Pandoc = frames },
}
