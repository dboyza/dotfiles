-- Check portable and macOS key routing, including native private-pasteboard classification.
local config_path = assert(arg[1], 'expected the WezTerm config path')
local clipboard_probe
local callbacks

-- Section: Portable mappings and platform aliases
for _, triple in ipairs({ 'aarch64-apple-darwin', 'x86_64-apple-darwin', 'x86_64-pc-windows-msvc', 'x86_64-unknown-linux-gnu' }) do
  local probe_result = 'text\n'
  local probe_success = true
  local probe_throws = false
  local performed
  local actions = setmetatable({}, {
    __index = function(_, name)
      return function(value) return { name = name, value = value } end
    end,
  })
  package.loaded.wezterm = {
    target_triple = triple,
    GLOBAL = {},
    plugin = { require = function() return { setup = function() end } end },
    config_builder = function() return {} end,
    mux = {},
    action = actions,
    action_callback = function(callback) return callback end,
    font_with_fallback = function(fonts) return fonts end,
    default_wsl_domains = function() return {} end,
    default_hyperlink_rules = function() return { { regex = 'default' } } end,
    json_parse = vim.json.decode,
    on = function(name, callback) callbacks[name] = callback end,
    run_child_process = function(command)
      if command[1] ~= '/usr/bin/osascript' then return false, '', '' end
      clipboard_probe = command[5]
      assert(performed and performed.name == 'PasteFrom', 'text must paste before the clipboard probe')
      if probe_throws then error('clipboard unavailable') end
      return probe_success, probe_result, ''
    end,
  }
  callbacks = {}
  local config = assert(loadfile(config_path))(config_path)
  local function binding(key, mods)
    for _, entry in ipairs(config.keys) do
      if entry.key == key and entry.mods == mods then return entry.action end
    end
  end
  local function sent_key(key, mods, expected_key, expected_mods)
    local action = assert(binding(key, mods), triple .. ': missing ' .. mods .. '+' .. key)
    assert(action.name == 'SendKey')
    assert(action.value.key == expected_key and action.value.mods == expected_mods)
  end
  for _, direction in ipairs({ 'LeftArrow', 'RightArrow', 'UpArrow', 'DownArrow' }) do
    sent_key(direction, 'CTRL', direction, 'CTRL')
  end
  assert(config.leader.key == 'Space' and config.leader.mods == 'CTRL|SHIFT')
  assert(binding('m', 'LEADER').value == 'toggle-window-size')
  assert((binding('m', 'CMD|SHIFT') ~= nil) == (triple:find('darwin') ~= nil))
  sent_key('p', 'CTRL|SHIFT', 'p', 'CTRL|SHIFT')
  sent_key('f', 'CTRL|SHIFT', 'f', 'CTRL|SHIFT')
  sent_key('UpArrow', 'CTRL|SHIFT', 'UpArrow', 'CTRL|SHIFT')
  sent_key('DownArrow', 'CTRL|SHIFT', 'DownArrow', 'CTRL|SHIFT')
  sent_key('-', 'CTRL', '-', 'CTRL')
  sent_key('_', 'CTRL', '_', 'CTRL')
  assert(binding('v', 'CTRL') == nil, 'Control+V must reach the application')
  assert(binding('v', 'CTRL|SHIFT').name == 'PasteFrom', 'portable text paste must remain available')

  for key, direction in pairs({ h = 'Left', j = 'Down', k = 'Up', l = 'Right' }) do
    assert(binding(key, 'LEADER').value == direction)
    local resize = binding(key, 'LEADER|SHIFT')
    assert(resize.name == 'AdjustPaneSize' and resize.value[1] == direction)
  end
  local seen = {}
  for _, entry in ipairs(config.keys) do
    local chord = entry.mods .. '+' .. entry.key
    assert(not seen[chord], 'duplicate WezTerm binding: ' .. chord)
    seen[chord] = true
  end
  for _, context in ipairs({
    { alt = false, title = '', process = 'zsh', sends = false },
    { alt = true, title = '', process = 'nvim', sends = true },
    { alt = false, title = 'tmux:session', process = 'zsh', sends = true },
    { alt = false, title = '', process = 'tmux', sends = true },
  }) do
    local performed
    local pane = {
      is_alt_screen_active = function() return context.alt end,
      get_title = function() return context.title end,
      get_foreground_process_name = function() return context.process end,
    }
    local window = { perform_action = function(_, action) performed = action end }
    for _, key in ipairs({ 'PageUp', 'PageDown' }) do
      for _, mods in ipairs({ 'NONE', 'CTRL' }) do
        binding(key, mods)(window, pane)
        if context.sends then
          assert(performed.name == 'SendKey' and performed.value.key == key and performed.value.mods == mods)
        else
          assert(performed.name == (mods == 'CTRL' and 'ScrollByLine' or 'ScrollByPage'))
        end
      end
    end
  end

  assert(binding('[', 'LEADER').name == 'ScrollToPrompt' and binding('[', 'LEADER').value == -1)
  assert(binding(']', 'LEADER').name == 'ScrollToPrompt' and binding(']', 'LEADER').value == 1)
  assert(binding('o', 'LEADER').name == 'Multiple', 'prefix o must select the last command output')
  local zone_click
  for _, entry in ipairs(config.mouse_bindings) do
    if entry.mods == 'ALT' and entry.event.Down and entry.event.Down.streak == 3 then zone_click = entry.action end
  end
  assert(zone_click and zone_click.name == 'SelectTextAtMouseCursor' and zone_click.value == 'SemanticZone',
    'Alt triple-click must select a semantic zone')
  assert(config.hyperlink_rules[1].regex == 'default', 'custom links must extend the default rules')

  -- ripgrep shares WezTerm's Rust regex syntax, so it can check the real link pattern.
  if vim.fn.executable('rg') == 1 then
    local pattern
    for _, rule in ipairs(config.hyperlink_rules) do
      if rule.format == 'dotfiles-edit:$0' then pattern = rule.regex end
    end
    local matches = vim.fn.systemlist({ 'rg', '--no-config', '-o', assert(pattern) },
      'at src/a-b.lua:42:7, ./x.py:9: error, plain.lua, 12:30, 127.0.0.1:8080 and README.md:1')
    assert(vim.deep_equal(matches, { 'src/a-b.lua:42:7', 'x.py:9', 'README.md:1' }) or
      vim.deep_equal(matches, { 'src/a-b.lua:42:7', './x.py:9', 'README.md:1' }), vim.inspect(matches))
  end

  -- Clicked file:line links open Neovim in a new tab of the same domain and directory.
  local open_uri = assert(callbacks['open-uri'])
  local spawned, typed
  local editor = { send_text = function(_, text) typed = text end }
  local link_window = { mux_window = function()
    return { spawn_tab = function(_, spec) spawned = spec; return {}, editor end }
  end }
  local function link_pane(domain)
    return {
      get_domain_name = function() return domain end,
      get_current_working_dir = function() return { file_path = '/work/repo' } end,
    }
  end
  local domain = triple:find('windows') and 'WSL:Fixture' or 'local'
  assert(open_uri(link_window, link_pane(domain), "dotfiles-edit:src/it's.lua:42:7") == false)
  assert(spawned.cwd == '/work/repo' and spawned.domain.DomainName == domain)
  assert(typed == "nvim +42 -- 'src/it'\\''s.lua'\n", typed)
  assert(open_uri(link_window, link_pane(domain), 'https://example.com') == nil, 'other links keep default handling')
  if triple:find('windows') then
    spawned = nil
    assert(open_uri(link_window, link_pane('local'), 'dotfiles-edit:a.lua:1') == false and spawned == nil,
      'native PowerShell panes must not receive a Neovim command')
  end

  assert(binding('w', 'CTRL|SHIFT').name == 'CloseCurrentTab')
  assert(binding('w', 'CTRL|SHIFT').value.confirm == true)
  if not triple:find('darwin') then
    assert(binding('[', 'CMD') == nil and binding(']', 'CMD') == nil and binding('w', 'CMD') == nil)
  end
  if triple:find('darwin') then
    assert(binding('[', 'CMD').name == 'ActivateTabRelative' and binding('[', 'CMD').value == -1)
    assert(binding(']', 'CMD').name == 'ActivateTabRelative' and binding(']', 'CMD').value == 1)
    assert(binding('w', 'CMD').name == 'CloseCurrentTab' and binding('w', 'CMD').value.confirm == true)
    sent_key('LeftArrow', 'CMD', 'Home', 'NONE')
    sent_key('RightArrow', 'CMD', 'End', 'NONE')
    sent_key('h', 'CMD', 'Home', 'NONE')
    sent_key('l', 'CMD', 'End', 'NONE')
    sent_key('LeftArrow', 'ALT', 'LeftArrow', 'CTRL')
    sent_key('RightArrow', 'ALT', 'RightArrow', 'CTRL')
    sent_key('UpArrow', 'CMD', 'Home', 'CTRL')
    sent_key('DownArrow', 'CMD', 'End', 'CTRL')
    local pane = {}
    local window = { perform_action = function(_, action, target)
      assert(target == pane, 'paste must target the original pane')
      performed = action
    end }
    for _, kind in ipairs({ 'text\n', 'image\n', '', 'unexpected\n' }) do
      probe_result, performed = kind, nil
      binding('v', 'CMD')(window, pane)
      if kind == 'image\n' then
        assert(performed.name == 'SendKey' and performed.value.key == 'v' and performed.value.mods == 'CTRL')
      else
        assert(performed.name == 'PasteFrom' and performed.value == 'Clipboard')
      end
    end
    probe_result, probe_success = 'image\n', false
    binding('v', 'CMD')(window, pane)
    assert(performed.name == 'PasteFrom', 'failed clipboard probe must preserve text paste')
    probe_throws = true
    binding('v', 'CMD')(window, pane)
    assert(performed.name == 'PasteFrom', 'unavailable clipboard probe must preserve text paste')
  else
    assert(binding('h', 'CMD') == nil and binding('l', 'CMD') == nil)
    assert(binding('v', 'CMD') == nil, 'macOS paste must not change Windows or WSL')
    assert(binding('LeftArrow', 'ALT') == nil and binding('LeftArrow', 'CMD') == nil)
  end
end

-- Section: Native clipboard format negotiation

-- Exercise Apple's real format negotiation on a private pasteboard, leaving the
-- user's general clipboard untouched. No screenshot data is read or generated.
if vim.uv.os_uname().sysname == 'Darwin' then
  local fixtures = {
    { types = {}, expected = 'text' },
    { types = { 'public.png' }, expected = 'image' },
    { types = { 'public.tiff' }, expected = 'image' },
    { types = { 'public.jpeg' }, expected = 'image' },
    { types = { 'public.utf8-plain-text' }, expected = 'text' },
    { types = { 'public.png', 'public.utf8-plain-text' }, expected = 'text' },
    { types = { 'public.tiff', 'public.utf16-external-plain-text' }, expected = 'text' },
    { types = { 'public.png', 'public.file-url' }, expected = 'text' },
  }
  for _, fixture in ipairs(fixtures) do
    local types_json = #fixture.types == 0 and '[]' or vim.json.encode(fixture.types)
    local probe = clipboard_probe:gsub('%$%.NSPasteboard%.generalPasteboard', 'fixtureBoard')
    local script = [[
      ObjC.import('AppKit');
      const fixtureBoard = $.NSPasteboard.pasteboardWithUniqueName;
      if (!fixtureBoard || typeof fixtureBoard.setStringForType !== 'function') {
        throw new Error('Private pasteboard unavailable. Run this native check with macOS pasteboard access.');
      }
      const fixtureTypes = ]] .. types_json .. [[;
      fixtureBoard.clearContents;
      fixtureTypes.forEach(type => fixtureBoard.setStringForType('fixture', type));
      const result = eval(]] .. vim.json.encode(probe) .. [[);
      fixtureBoard.releaseGlobally;
      result;
    ]]
    local result = vim.fn.system({ '/usr/bin/osascript', '-l', 'JavaScript', '-e', script })
    assert(vim.v.shell_error == 0, result)
    assert(vim.trim(result) == fixture.expected, 'unexpected native clipboard classification: ' .. result)
  end
end

print('WezTerm keyboard routing passed')
