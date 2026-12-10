-- Speaker notes kept in notes.qmd, next to the document. Each level-1 section
-- of notes.qmd is titled with the identifier of a slide and holds the notes
-- of that slide:
--
--   # why-it-matters
--
--   PCA is known to find maximum variance directions, unsupervisedly.
--
-- The notes go right after the title of the slide. The section `title-slide`
-- holds the notes of the title slide, which is built from the metadata. A
-- section whose title matches no slide is reported on stderr.

local notes_path = pandoc.path.join({
  pandoc.path.directory(quarto.doc.input_file), "notes.qmd"
})

local function read_notes()
  local notes, order = {}, {}
  local file = io.open(notes_path, "r")
  if not file then
    return notes, order
  end
  local doc = pandoc.read(file:read("a"), "markdown")
  file:close()
  local id
  for _, block in ipairs(doc.blocks) do
    if block.t == "Header" and block.level == 1 then
      id = pandoc.utils.stringify(block.content)
      notes[id] = pandoc.Blocks({})
      table.insert(order, id)
    elseif id then
      notes[id]:insert(block)
    end
  end
  return notes, order
end

-- The speaker view shows the content of each note in 1.2em: a smaller font
-- inside, so that longer notes fit. Not on the title slide, whose notes go in
-- an attribute where Quarto does not escape the quotes of a style.
local function smaller(content)
  return pandoc.Div(content, pandoc.Attr("", {}, { style = "font-size: 0.75em;" }))
end

function Pandoc(doc)
  local notes, order = read_notes()
  local used = {}
  if notes["title-slide"] then
    local attributes = doc.meta["title-slide-attributes"] or pandoc.MetaMap({})
    attributes["data-notes"] = pandoc.MetaBlocks(notes["title-slide"])
    doc.meta["title-slide-attributes"] = attributes
    used["title-slide"] = true
  end
  local blocks = pandoc.Blocks({})
  for _, block in ipairs(doc.blocks) do
    blocks:insert(block)
    if block.t == "Header" and notes[block.identifier] then
      blocks:insert(pandoc.Div({ smaller(notes[block.identifier]) }, pandoc.Attr("", { "notes" })))
      used[block.identifier] = true
    end
  end
  for _, id in ipairs(order) do
    if not used[id] then
      io.stderr:write("notes.lua: no slide with identifier '" .. id .. "'\n")
    end
  end
  doc.blocks = blocks
  return doc
end
