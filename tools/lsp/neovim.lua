local folder = vim.fn.tempname()
vim.fn.mkdir(folder .. "/Loom", "p")
local function write(name, lines) vim.fn.writefile(lines, folder .. "/" .. name) end
write("prelude.loom", { "component Badge(text) { Text(text) }" })
write("Loom/parts.loom", { "component Tile(text) { Text(text) }" })
write("Loom/two.loom", { 'import "./parts.loom"', 'Tile(text: "b")' })
write("Loom/one.loom", { 'import parts from "./parts.loom"', 'parts.Tile(text: "a")', 'Badge(text: "Привет 🙂")' })

vim.filetype.add({ extension = { loom = "loom" } })
vim.lsp.config("loomc", { cmd = { os.getenv("LOOMC") or "loomc", "lsp", "--prelude", folder .. "/prelude.loom" }, filetypes = { "loom" }, root_markers = { ".git" } })
vim.lsp.enable("loomc")
vim.cmd.edit(folder .. "/Loom/one.loom")

local buffer, client = vim.api.nvim_get_current_buf(), nil
local function expect(name, found, wanted)
    if not vim.deep_equal(found, wanted) then
        io.stderr:write(("%s: expected %s, found %s\n"):format(name, vim.inspect(wanted), vim.inspect(found)))
        os.exit(1)
    end
    io.stdout:write("ok " .. name .. "\n")
end
local function issues(name, wanted)
    local function found() return vim.tbl_map(function(item) return { item.lnum, item.col, item.end_col } end, vim.diagnostic.get(buffer)) end
    vim.wait(20000, function() return vim.deep_equal(found(), wanted) end)
    expect(name, found(), wanted)
end
local function ask(method, line, column)
    vim.api.nvim_win_set_cursor(0, { line, column })
    local params = vim.lsp.util.make_position_params(0, client.offset_encoding)
    params.context = method == "textDocument/references" and { includeDeclaration = true } or nil
    return assert(client:request_sync(method, params, 20000, buffer)).result
end
local function place(answer) return { vim.fn.fnamemodify(vim.uri_to_fname(answer.uri), ":t"), answer.range.start.line, answer.range.start.character } end

vim.wait(20000, function()
    client = vim.lsp.get_clients({ bufnr = buffer })[1]
    return client and client.initialized
end)
expect("the server started", client and client.name, "loomc")
vim.api.nvim_buf_set_lines(buffer, 3, 3, false, { '/* 🙂 */ Txt("a")' })
issues("a wrong name is marked", { { 3, 11, 14 } })
vim.api.nvim_buf_set_text(buffer, 3, 11, 3, 14, { "Text" })
issues("the mark goes away", {})
expect("definition in a module", place(ask("textDocument/definition", 2, 8)), { "parts.loom", 0, 10 })
expect("definition in the prelude", place(ask("textDocument/definition", 3, 2)), { "prelude.loom", 0, 10 })
local places = vim.tbl_map(function(item) return place(item)[1] end, ask("textDocument/references", 2, 8))
table.sort(places)
expect("references", places, { "one.loom", "parts.loom", "two.loom" })
expect("hover", ask("textDocument/hover", 4, 12).contents.value:sub(1, 7), "```loom")
expect("argument help", ask("textDocument/signatureHelp", 3, 6).signatures[1].label:sub(1, 5), "Badge")
vim.api.nvim_buf_set_lines(buffer, 4, 4, false, { "VSta" })
vim.api.nvim_win_set_cursor(0, { 5, 4 })
expect("completion", ask("textDocument/completion", 5, 4).items[1].label, "VStack")
vim.api.nvim_buf_set_lines(buffer, 4, 5, false, { "VStack {", 'Text("x")', "}" })
vim.bo.expandtab, vim.bo.shiftwidth = true, 4
vim.lsp.buf.format({ async = false, timeout_ms = 20000 })
expect("formatting", vim.api.nvim_buf_get_lines(buffer, 4, 7, false), { "VStack {", '    Text("x")', "}" })
client:stop()
expect("the server stopped", vim.wait(5000, function() return client:is_stopped() end), true)
vim.fn.delete(folder, "rf")
os.exit(0)
