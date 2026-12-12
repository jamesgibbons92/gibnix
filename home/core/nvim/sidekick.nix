{pkgs, ...}: {
  programs.neovim = {
    plugins = with pkgs; [
      vimPlugins.sidekick-nvim
    ];

    initLua =
      /*
      lua
      */
      ''
        -- herdr session backend: sidekick only discovers tmux/zellij panes natively,
        -- so expose herdr's detected agent panes as external sessions.
        if vim.env.HERDR_ENV and vim.fn.executable("herdr") == 1 then
          local Herdr = {}
          Herdr.__index = Herdr

          local function herdr(args, opts)
            local res = vim.system(vim.list_extend({ "herdr" }, args), { text = true }):wait()
            if res.code ~= 0 then
              if not (opts and opts.quiet) then
                vim.notify("herdr " .. table.concat(args, " ") .. " failed: " .. (res.stderr or ""), vim.log.levels.ERROR)
              end
              return nil
            end
            return res.stdout
          end

          function Herdr:init()
            self.external = true
            self.priority = 10
          end

          function Herdr.sessions()
            local out = herdr({ "agent", "list" }, { quiet = true })
            local ok, data = pcall(vim.json.decode, out or "")
            if not ok or type(data) ~= "table" then
              return {}
            end
            local tools = require("sidekick.config").tools()
            local ret = {}
            for _, a in ipairs((data.result or {}).agents or {}) do
              local tool = tools[a.agent]
              local ws = vim.env.HERDR_WORKSPACE_ID
              if tool and a.pane_id ~= vim.env.HERDR_PANE_ID and (not ws or a.workspace_id == ws) then
                ret[#ret + 1] = {
                  id = "herdr " .. a.pane_id,
                  cwd = a.foreground_cwd or a.cwd,
                  tool = tool,
                  herdr_pane_id = a.pane_id,
                  mux_session = a.workspace_id,
                }
              end
            end
            return ret
          end

          function Herdr:is_running()
            return self.herdr_pane_id ~= nil
          end

          function Herdr:attach() end

          function Herdr:start()
            error("herdr backend cannot start sessions; launch the agent in a herdr pane")
          end

          function Herdr:send(text)
            -- bracketed paste so embedded newlines don't submit early
            herdr({ "pane", "send-text", self.herdr_pane_id, "\27[200~" .. text:gsub("\n+$", "") .. "\27[201~" })
          end

          function Herdr:submit()
            herdr({ "pane", "send-keys", self.herdr_pane_id, "enter" })
          end

          function Herdr:dump()
            return herdr({ "pane", "read", self.herdr_pane_id, "--source", "recent", "--format", "ansi" })
          end

          require("sidekick.cli.session").register("herdr", Herdr)
        end

        require("sidekick").setup({
          cli = {
            win = {
              mux = {
                backend = "tmux",
                enabled = false,
             },
            },
          },
        })
        vim.keymap.set('n', '<leader>aa', function() require("sidekick.cli").toggle({ name = "opencode", focus = true }) end, { desc = 'Sidekick Opencode' })
        vim.keymap.set({ "n", "x", "i", "t" }, '<C-_>', function() require("sidekick.cli").focus() end, { desc = 'Sidekick Toggle Focus' })
        vim.keymap.set({ "x", "n" }, "<leader>at", function() require("sidekick.cli").send({ msg = "{this}" }) end, { desc = 'Send this' })
        vim.keymap.set('x', "<leader>av", function() require("sidekick.cli").send({ msg = "{selection}" }) end, { desc = "Send Selection" })
        vim.keymap.set({ "x", "n" }, "<leader>ap", function() require("sidekick.cli").prompt() end, { desc = "Select prompt" })
        vim.keymap.set('n', "<tab>", function() if not require("sidekick").nes_jump_or_apply() then return "<Tab>" end end, { desc = "Goto/apply next edit" })
        vim.keymap.set('n', "<leader>au", function() require("sidekick.nes").update() end, { desc = "NES update" })
      '';
  };
}
