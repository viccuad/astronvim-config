-- Move opencode.nvim mappings from <Leader>O to <Leader>o.
-- octo.nvim keeps <Leader>O. Both community packs use the same prefix,
-- and opencode loads last, so it overwrites the shared octo sub-keys.
--
-- The astrocommunity pack targets opencode.nvim v1. On the main branch (v2),
-- prompts go to the most recently updated session for the Neovim cwd only.
-- OpenCode TUIs run outside Neovim, often in a parent directory of the cwd,
-- and the server does not report which session each TUI shows.
--
-- This file wraps Server.resolve_session. Prompts go to the most recently
-- updated session in the cwd or in a parent directory of the cwd. A session
-- that you choose is pinned for the cwd. Context.format sends absolute paths,
-- because the agent resolves relative paths against the session directory,
-- which is not known when the context renders.

---@type table<string, opencode.server.Session>
local pinned = {}

---@param server opencode.server.Server
---@return Promise<opencode.server.Session?>
local function latest_session(server)
  local Promise = require "opencode.promise"
  local cwd = vim.fn.getcwd()
  local dirs = { cwd }
  for dir in vim.fs.parents(cwd) do
    table.insert(dirs, dir)
  end
  local requests = {}
  for _, dir in ipairs(dirs) do
    local path = "/api/session?order=desc&parentID=null&archived=false&limit=1&directory=" .. vim.uri_encode(dir)
    table.insert(requests, server:request(path, "GET"))
  end
  return Promise.all(requests):next(function(responses)
    local latest
    for _, response in ipairs(responses) do
      local session = response and response.data and response.data[1]
      if session and (not latest or session.time.updated > latest.time.updated) then latest = session end
    end
    return Promise.resolve(latest)
  end)
end

---@param server opencode.server.Server
---@return Promise<opencode.server.Session?> session `nil` to follow the latest session.
local function choose_session(server)
  local Promise = require "opencode.promise"
  local cwd = vim.fn.getcwd()
  return server
    :request("/api/session?order=desc&parentID=null&limit=50", "GET")
    :next(function(response)
      local items = { { follow = true } }
      for _, session in ipairs(response and response.data or {}) do
        if not (session.time and session.time.archived) then table.insert(items, session) end
      end
      return require("opencode.promise.ui").select(items, {
        prompt = "OpenCode session: ",
        format_item = function(item)
          if item.follow then return "Latest session in " .. vim.fn.fnamemodify(cwd, ":~") .. " or a parent" end
          return item.title .. "  " .. vim.fn.fnamemodify(item.location.directory, ":~")
        end,
      })
    end)
    :next(function(item)
      pinned[cwd] = not item.follow and item or nil
      return Promise.resolve(pinned[cwd])
    end)
end

local function select_session()
  require("opencode.server.discovery")
    .get()
    :next(choose_session)
    :next(function(session)
      local target = session and session.title or "latest session in the cwd or a parent"
      vim.notify("OpenCode targets " .. target, vim.log.levels.INFO, { title = "opencode" })
    end)
    :catch(function(err)
      if err then vim.notify(err, vim.log.levels.ERROR, { title = "opencode" }) end
    end)
end

local function patch_plugin()
  local Promise = require "opencode.promise"
  local Server = require "opencode.server"
  Server.resolve_session = function(self)
    local session = pinned[vim.fn.getcwd()]
    if session then return Promise.resolve(session) end
    return latest_session(self):next(function(latest)
      if latest then return Promise.resolve(latest) end
      return choose_session(self):next(function(chosen)
        if chosen then return Promise.resolve(chosen) end
        return Promise.reject("No OpenCode session found for `" .. vim.fn.getcwd() .. "` or its parents.")
      end)
    end)
  end

  local Context = require "opencode.context"
  local format = Context.format
  Context.format = function(opts) return format(vim.tbl_extend("force", opts, { rel = false })) end
end

return {
  {
    "NickvanDyke/opencode.nvim",
    branch = "main",
    version = false,
    init = function()
      vim.g.opencode_opts = {
        server = {
          start = false,
        },
      }
    end,
    config = patch_plugin,
  },
  {
    "AstroNvim/astrocore",
    ---@param opts AstroCoreOpts
    opts = function(_, opts)
      local maps = assert(opts.mappings)
      local old, new = "<Leader>O", "<Leader>o"

      -- Move the opencode mappings to the new prefix.
      maps.n[new] = { desc = require("astroui").get_icon("OpenCode", 1, true) .. "OpenCode" }
      maps.v[new] = { desc = require("astroui").get_icon("OpenCode", 1, true) .. "OpenCode" }
      for _, suffix in ipairs { "a", "e", "s" } do
        maps.n[new .. suffix] = maps.n[old .. suffix]
      end
      for _, suffix in ipairs { "a", "s" } do
        maps.v[new .. suffix] = maps.v[old .. suffix]
      end
      for _, suffix in ipairs { "", "a", "+", "s" } do
        maps.v[old .. suffix] = false
      end
      maps.n[new .. "c"] = { select_session, desc = "Choose target session" }

      -- These pack mappings call v1 APIs that v2 does not have: toggle(),
      -- prompt() with append, and the session.new and session.half.page.*
      -- TUI commands.
      maps.n[old .. "+"] = false
      maps.n[old .. "n"] = false
      maps.n["<S-C-u>"] = false
      maps.n["<S-C-d>"] = false

      -- Restore the octo.nvim group labels that opencode overwrote.
      maps.n[old] = { desc = require("astroui").get_icon("Octo", 1, true) .. "Octo" }
      maps.n[old .. "a"] = { desc = "Assignee/Reviewer" }
      maps.n[old .. "e"] = { desc = "Reaction" }
      maps.n[old .. "s"] = { desc = "Review" }
      maps.n[old .. "t"] = { desc = "Threads" }
    end,
  },
}
