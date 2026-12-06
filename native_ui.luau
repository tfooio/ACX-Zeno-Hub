-- native_ui.luau: the hub's widget API (the Obsidian subset acx.luau uses) drawn with the GAME'S OWN UI kit, so the menu is a real game window.
-- Why: owner asked (2026-12-03) for a window that is "part of the game's real UI". The game builds every window with Fusion + ReplicatedStorage.Client.ui.kit;
-- we call those same modules (WindowShell, Card, Label, PillToggle, Dropdown, Slider, TabBar, TickBox, LabelledButtonNEW) with our own Fusion scope.
-- Fail-visible: returns nil, reason when any kit module has changed shape; acx.luau then falls back to Obsidian and logs the reason. See docs/features/native-window.md.
-- Verified live 2026-12-03 on GilbertXII (overworld): WindowShell + Label + PillToggle render natively.
return function(env)
	local RS = game:GetService("ReplicatedStorage")
	local UIS = game:GetService("UserInputService")
	local Players = game:GetService("Players")
	local LP = Players.LocalPlayer
	local log = env.log or function() end
	local oldId = getidentity and getidentity() or 8
	if setthreadidentity then pcall(setthreadidentity, 2) end -- the game's client modules need identity 2
	local ok, K = pcall(function()
		local kit = RS.Client.ui.kit
		local k = {
			Fusion = require(RS.Packages.Fusion),
			WindowShell = require(kit.WindowShell),
			Card = require(kit.Card),
			Label = require(kit.Label),
			PillToggle = require(kit.PillToggle),
			Dropdown = require(kit.Dropdown),
			Slider = require(kit.Slider),
			TickBox = require(kit.TickBox),
			TabBar = require(kit.TabBar),
			SectionHeading = require(kit.SectionHeading),
			Button = require(RS.Client.ui.generic.ThemedButton.LabelledButtonNEW),
			ButtonThemes = require(RS.Config.ui.ButtonThemes),
			Icons = require(RS.Config.ui.Icons),
			Accents = require(RS.Config.ui.WindowAccents),
			Theme = require(RS.Config.ui.Theme),
		}
		return k
	end)
	-- optional: the game's own champion picker popup. Without it AddChampionPicker is simply absent and acx.luau keeps its plain dropdown.
	local okPick, pick = pcall(function()
		return {
			Popup = require(RS.Client.ui.inventory.SelectionPopup.ChampionSelectionPopup),
			Box = require(RS.Client.ui.inventory.ChampionBox), -- the unit card the popup grid uses
			AutoScale = require(RS.Client.ui.generic.AutoScaleScreenGui),
			CDS = require(RS.Client.services.ClientDataService),
		}
	end)
	if setthreadidentity then pcall(setthreadidentity, oldId) end
	if not ok then return nil, "kit load failed: " .. tostring(K) end
	if okPick then K.Pick = pick else log("INFO native champion picker unavailable", tostring(pick)) end
	local Fusion = K.Fusion
	local Children, Child, peek = Fusion.Children, Fusion.Child, Fusion.peek
	local scope = Fusion.scoped(Fusion)

	local Lib = { Options = {}, Toggles = {}, Tabs = {}, Native = true, _unload = {}, Unloaded = false }
	local conns = {}
	local function safe(tag, fn, ...)
		local o, e = xpcall(fn, debug.traceback, ...)
		if not o then log("ERROR native " .. tag, e) end
		return o
	end
	function Lib:OnUnload(fn) table.insert(self._unload, fn) end

	local gui = Instance.new("ScreenGui")
	gui.Name = "ZenoWindow"
	gui.ResetOnSpawn = false
	gui.DisplayOrder = 20
	gui.IgnoreGuiInset = true
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	Lib.Gui = gui

	local isOpen = scope:Value(false)
	local selTab = scope:Value("")
	local tabsState = scope:Value({})
	local tabFrames = {}
	local order = 0
	local function nextOrder() order += 1 return order end

	-- Title Case for every label the player reads (owner rule 2026-12-03). Keeps words that already have capitals (FPS, HP, x2); small words stay lower inside a title.
	local SMALL = { a = 1, an = 1, the = 1, of = 1, to = 1, ["in"] = 1, on = 1, at = 1, ["for"] = 1, ["and"] = 1, ["or"] = 1, vs = 1, per = 1, as = 1, by = 1, with = 1, from = 1 }
	local function tc(str)
		str = tostring(str or "")
		local n = 0
		return (str:gsub("(%S+)", function(w)
			n += 1
			if w:find("%u", 2) or w:find("%d") and not w:find("%a%a") then return w end
			local bare = w:lower():gsub("[%p]", "")
			if n > 1 and SMALL[bare] then return w:lower() end
			return (w:gsub("^(%p*)(%l)", function(pre, c) return pre .. c:upper() end))
		end))
	end
	Lib.TitleCase = tc

	-- text must never spill out of its box: wrapping labels wrap, fixed-size labels shrink (min_size) then end in "..."
	local function KLabel(sc, cfg)
		if cfg.TextWrapped == nil and cfg.TextTruncate == nil then
			if cfg.auto_height then cfg.TextWrapped = true else cfg.TextTruncate = Enum.TextTruncate.AtEnd end
		end
		return K.Label(sc, cfg)
	end

	-- ===== row building blocks (sizes in the window's reference pixels; the shell scales them) =====
	local ROW_H, ROW_H2 = 64, 88
	local function newRow(parent, title, desc, rowH, rightW)
		rightW = rightW or 150
		local hasDesc = desc and desc ~= ""
		local open = scope:Value(false)
		local base = rowH or (hasDesc and ROW_H2 or ROW_H)
		local card = K.Card(scope, {
			Name = "Row", variant = "empty", LayoutOrder = nextOrder(), Size = UDim2.new(1, 0, 0, base),
			AutomaticSize = (not rowH and hasDesc) and Enum.AutomaticSize.Y or Enum.AutomaticSize.None,
			ZIndex = scope:Computed(function(use) return use(open) and 2 or 1 end),
		})
		if not rowH and hasDesc then
			local min = Instance.new("UISizeConstraint") min.MinSize = Vector2.new(0, base) min.Parent = card
		end
		local tl
		if title and title ~= "" then
			if hasDesc then
				local col = Instance.new("Frame")
				col.Name = "Text" col.BackgroundTransparency = 1 col.Position = UDim2.fromOffset(17, 8) col.Size = UDim2.new(1, -17 - rightW, 0, 0) col.AutomaticSize = Enum.AutomaticSize.Y
				local l = Instance.new("UIListLayout") l.Padding = UDim.new(0, 2) l.SortOrder = Enum.SortOrder.LayoutOrder l.Parent = col
				local pd = Instance.new("UIPadding") pd.PaddingBottom = UDim.new(0, 12) pd.Parent = col
				tl = KLabel(scope, { Name = "Title", role = "heading", size = 24, min_size = 16, text = tc(title), no_translate = true, LayoutOrder = 1, Size = UDim2.new(1, 0, 0, 34) })
				tl.Parent = col
				KLabel(scope, { Name = "Description", role = "caption", size = 17, min_size = 11, text = desc, no_translate = true, LayoutOrder = 2, auto_height = true, Size = UDim2.new(1, 0, 0, 0), TextXAlignment = Enum.TextXAlignment.Left }).Parent = col
				col.Parent = card
			else
				tl = KLabel(scope, { Name = "Title", role = "heading", size = 24, min_size = 16, text = tc(title), no_translate = true, Position = UDim2.new(0, 17, 0.5, -17), Size = UDim2.new(1, -17 - rightW, 0, 34) })
				tl.Parent = card
			end
		end
		card.Parent = parent
		return card, open, tl
	end

	local function hoverCaption(card, desc) end -- tooltips are shown as the row's description line instead

	-- ===== value objects (Obsidian-compatible fields: Type, Idx, Value, SetValue, OnChanged) =====
	local function register(tbl, idx, o)
		o.Idx = idx
		o._cb = {}
		function o:OnChanged(fn) table.insert(self._cb, fn) return self end
		function o:_fire()
			if self.Callback then safe("callback " .. tostring(idx), self.Callback, self.Value) end
			for _, f in self._cb do safe("changed " .. tostring(idx), f, self.Value) end
		end
		tbl[idx] = o
		return o
	end

	local function toggleWidget(box, idx, cfg)
		local card = newRow(box._parent, cfg.Text, cfg.Tooltip, nil, 130)
		local o = register(Lib.Toggles, idx, { Type = "Toggle", Value = cfg.Default == true, Callback = cfg.Callback, Text = cfg.Text, _card = card })
		local state = scope:Value(o.Value)
		function o:SetValue(v)
			v = v == true
			if v == self.Value then return end
			self.Value = v
			state:set(v)
			self:_fire()
		end
		function o:SetVisible(v) card.Visible = v end
		K.PillToggle(scope, {
			Name = "Toggle", value = state, AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -20, 0.5, 0), Size = UDim2.fromOffset(88, 44),
			on_change = function(v) o:SetValue(v) end,
		}).Parent = card
		return o
	end

	local function sliderWidget(box, idx, cfg)
		local card = newRow(box._parent, cfg.Text, nil, 88)
		local rounding = cfg.Rounding or 0
		local o = register(Lib.Options, idx, { Type = "Slider", Value = cfg.Default or cfg.Min, Min = cfg.Min, Max = cfg.Max, Callback = cfg.Callback, Text = cfg.Text })
		local state = scope:Value(o.Value)
		local function fmt(v) return (v == math.floor(v)) and string.format("%d", v) or string.format("%." .. math.max(rounding, 1) .. "f", v) end
		local vbox = K.Card(scope, { Name = "ValueBox", variant = "field", AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -18, 0, 10), Size = UDim2.fromOffset(120, 40) })
		local tb = Instance.new("TextBox") -- typeable value: type a number, Enter or click away applies it
		tb.Name = "Value" tb.BackgroundTransparency = 1 tb.Size = UDim2.new(1, -12, 1, 0) tb.Position = UDim2.fromOffset(6, 0)
		tb.ClearTextOnFocus = false tb.TextSize = 22 tb.TextColor3 = Color3.new(1, 1, 1) tb.ClipsDescendants = true
		tb.Font = Enum.Font.GothamBold tb.Text = fmt(o.Value) .. (cfg.Suffix or "")
		tb.Parent = vbox
		local function show() if not tb:IsFocused() then tb.Text = fmt(o.Value) .. (cfg.Suffix or "") end end
		tb.Focused:Connect(function() tb.Text = fmt(o.Value) end)
		tb.FocusLost:Connect(function()
			local n = tonumber(tb.Text:match("-?%d+%.?%d*"))
			if n then o:SetValue(n) end
			tb.Text = fmt(o.Value) .. (cfg.Suffix or "")
		end)
		scope:Observer(state):onChange(show)
		vbox.Parent = card
		function o:SetValue(v)
			v = math.clamp(tonumber(v) or self.Min, self.Min, self.Max)
			local m = 10 ^ rounding
			v = math.floor(v * m + 0.5) / m
			if v == self.Value then return end
			self.Value = v
			state:set(v)
			self:_fire()
		end
		local step = rounding > 0 and 1 / 10 ^ rounding or 1
		K.Slider(scope, {
			Name = "Slider", value = state, min = cfg.Min, max = cfg.Max, step = step,
			on_change = function(v) o:SetValue(v) end, on_release = function(v) o:SetValue(v) end,
			AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0.5, 0, 1, -26), Size = UDim2.new(1, -42, 0, 30),
		}).Parent = card
		return o
	end

	local function buttonWidget(box, a, b)
		local cfg = type(a) == "table" and a or { Text = a, Func = b }
		local card = newRow(box._parent, nil, nil, 64)
		local o = { Type = "Button", Text = cfg.Text }
		local label = scope:Value(tc(cfg.Text or ""))
		function o:SetText(t) label:set(tc(t)) self.Text = t end
		function o:SetVisible(v) card.Visible = v end
		K.Button(scope, {
			Name = "Button", size_variant = "small", label_text = label, label_no_translate = true,
			reactive_theme = K.ButtonThemes.getReactive(scope, cfg.Risky and "red" or "dark_grey"),
			AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.new(1, -24, 0, 44),
			on_activate = function() safe("button " .. tostring(cfg.Text), cfg.Func or cfg.Callback or function() end) end,
		}).Parent = card
		return o
	end

	local function labelWidget(box, text, wrap)
		local lbl = scope:Value(text or "")
		local card = K.Card(scope, { Name = "Info", variant = "empty", LayoutOrder = nextOrder(), Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y })
		KLabel(scope, {
			Name = "Text", role = "body", size = 20, text = lbl, no_translate = true, auto_height = true,
			Position = UDim2.new(0, 17, 0, 10), Size = UDim2.new(1, -34, 0, 0), TextXAlignment = Enum.TextXAlignment.Left,
		}).Parent = card
		local pad = Instance.new("UIPadding") pad.PaddingBottom = UDim.new(0, 12) pad.Parent = card
		card.Parent = box._parent
		local o = { Type = "Label", Text = text }
		function o:SetText(t) lbl:set(t) self.Text = t end
		function o:SetVisible(v) card.Visible = v end
		-- chained key picker: Library:AddLabel("Menu keybind"):AddKeyPicker(idx, cfg)
		function o:AddKeyPicker(idx, cfg)
			local mn = Instance.new("UISizeConstraint") mn.MinSize = Vector2.new(0, 64) mn.Parent = card -- room for the key button
			local kp = register(Lib.Options, idx, { Type = "KeyPicker", Mode = cfg.Mode or "Toggle", Value = cfg.Default or "None", Modifiers = {}, Toggled = false, Text = cfg.Text })
			local shown = scope:Value(kp.Value)
			function kp:SetValue(t)
				local key = type(t) == "table" and t[1] or t
				if type(key) ~= "string" or key == "" then return end
				self.Value = key
				shown:set(key)
				self:_fire()
			end
			local listening = false
			local btn = K.Button(scope, {
				Name = "Key", size_variant = "small", label_text = scope:Computed(function(use) return listening and "..." or use(shown) end), label_no_translate = true,
				reactive_theme = K.ButtonThemes.getReactive(scope, "dark_grey"),
				AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -16, 0.5, 0), Size = UDim2.fromOffset(150, 44),
				on_activate = function() listening = true shown:set("...") end,
			})
			btn.Parent = card
			table.insert(conns, UIS.InputBegan:Connect(function(i)
				if not listening or i.UserInputType ~= Enum.UserInputType.Keyboard then return end
				listening = false
				if i.KeyCode == Enum.KeyCode.Escape then shown:set(kp.Value) return end
				kp:SetValue(i.KeyCode.Name)
			end))
			return kp
		end
		return o
	end

	local function inputWidget(box, idx, cfg)
		local card = newRow(box._parent, cfg.Text, cfg.Tooltip, nil, 360)
		local o = register(Lib.Options, idx, { Type = "Input", Value = cfg.Default or "", Callback = cfg.Callback, Text = cfg.Text })
		local field = K.Card(scope, { Name = "Field", variant = "field", AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -16, 0.5, 0), Size = UDim2.fromOffset(330, 44) })
		local tb = Instance.new("TextBox")
		tb.BackgroundTransparency = 1
		tb.Size = UDim2.new(1, -20, 1, 0)
		tb.Position = UDim2.fromOffset(10, 0)
		tb.TextXAlignment = Enum.TextXAlignment.Left
		tb.ClearTextOnFocus = false
		tb.TextSize = 20
		tb.TextColor3 = Color3.new(1, 1, 1)
		tb.PlaceholderColor3 = Color3.fromRGB(140, 146, 160)
		tb.PlaceholderText = cfg.Placeholder or ""
		tb.Text = o.Value
		tb.ClipsDescendants = true
		local ref = field:FindFirstChildWhichIsA("TextLabel", true)
		local lbl = card:FindFirstChild("Title")
		if lbl and lbl:IsA("TextLabel") then tb.FontFace = lbl.FontFace end
		tb.Parent = field
		field.Parent = card
		function o:SetValue(v)
			v = tostring(v or "")
			if v == self.Value then return end
			self.Value = v
			tb.Text = v
			self:_fire()
		end
		tb.FocusLost:Connect(function() if tb.Text ~= o.Value then o.Value = tb.Text o:_fire() end end)
		return o
	end

	-- single choice: the game's own Dropdown; multi choice: a button that expands into a tick list inside the row (no popups to clip)
	local function dropdownWidget(box, idx, cfg)
		local multi = cfg.Multi == true
		local values = table.clone(cfg.Values or {})
		local card, open = newRow(box._parent, cfg.Text, cfg.Tooltip, nil, 320)
		local o = register(Lib.Options, idx, { Type = "Dropdown", Multi = multi, Values = values, Callback = cfg.Callback, Text = cfg.Text, Value = multi and {} or nil })
		local function norm(d)
			if multi then
				local r = {}
				if type(d) == "table" then
					for k, v in d do
						if type(k) == "number" then r[v] = true elseif v then r[k] = true end
					end
				end
				return r
			end
			if type(d) == "number" then return values[d] end
			return d
		end
		o.Value = norm(cfg.Default)
		local holder = Instance.new("Frame")
		holder.Name = "Holder" holder.BackgroundTransparency = 1 holder.Size = UDim2.fromScale(1, 1) holder.Parent = card
		local build
		local iconMode = cfg.Icons ~= nil and not multi
		if not multi then
			local state = scope:Value(o.Value)
			local sels = {}
			local shownName = scope:Value("")
			local function paintSel()
				for v, st in sels do st:set(o.Value == v) end
				shownName:set(o.Value and tc((cfg.Labels and cfg.Labels[o.Value]) or o.Value) or "")
			end
			function o:SetValue(v)
				v = norm(v)
				if v == self.Value then return end
				self.Value = v
				state:set(v)
				paintSel()
				self:_fire()
			end
			local tilesCard, tilesOrder
			local pickCard, pickFrame
			if not iconMode then
				pickCard = K.Card(scope, { Name = "Options", variant = "empty", LayoutOrder = nextOrder(), Size = UDim2.new(1, 0, 0, 0), Visible = false })
				pickCard.Parent = box._parent
			end
			local function setPick(e)
				open:set(e)
				pickCard.Visible = e
				if pickFrame then pickFrame:Destroy() pickFrame = nil end
				if not e then return end
				pickCard.Size = UDim2.new(1, 0, 0, math.min(#values, 7) * 40 + 16)
				pickFrame = Instance.new("ScrollingFrame")
				pickFrame.Name = "Options" pickFrame.BackgroundTransparency = 1 pickFrame.BorderSizePixel = 0
				pickFrame.ScrollBarThickness = 4 pickFrame.AutomaticCanvasSize = Enum.AutomaticSize.Y pickFrame.CanvasSize = UDim2.new()
				pickFrame.Position = UDim2.fromOffset(12, 8) pickFrame.Size = UDim2.new(1, -24, 1, -16)
				local ll = Instance.new("UIListLayout") ll.Padding = UDim.new(0, 4) ll.Parent = pickFrame
				for i, v in values do
					local r = Instance.new("TextButton")
					r.Text = "" r.BackgroundTransparency = 1 r.Size = UDim2.new(1, -8, 0, 36) r.LayoutOrder = i
					KLabel(scope, { Name = "Name", role = "body", size = 20, text = tc((v == o.Value and "> " or "") .. ((cfg.Labels and cfg.Labels[v]) or v)), no_translate = true, Position = UDim2.new(0, 8, 0, 0), Size = UDim2.new(1, -16, 1, 0), TextXAlignment = Enum.TextXAlignment.Left }).Parent = r
					r.Activated:Connect(function() o:SetValue(v) setPick(false) end)
					r.Parent = pickFrame
				end
				pickFrame.Parent = pickCard
			end
			function build()
				holder:ClearAllChildren()
				if iconMode then
					if tilesCard then tilesCard:Destroy() end
					sels = {}
					tilesOrder = tilesOrder or nextOrder() -- kept on a rebuild (SetValues), so the tiles stay right under their title
					tilesCard = K.Card(scope, { Name = "Choices", variant = "empty", LayoutOrder = tilesOrder, Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y })
					local g = Instance.new("UIGridLayout") g.CellSize = UDim2.fromOffset(124, 136) g.CellPadding = UDim2.fromOffset(10, 10) g.SortOrder = Enum.SortOrder.LayoutOrder g.Parent = tilesCard
					local pd = Instance.new("UIPadding") pd.PaddingTop = UDim.new(0, 12) pd.PaddingBottom = UDim.new(0, 12) pd.PaddingLeft = UDim.new(0, 12) pd.Parent = tilesCard
					for i, v in values do
						local st = scope:Value(o.Value == v)
						sels[v] = st
						local tile = K.Card(scope, { Name = "Tile", variant = "card", selected = st, LayoutOrder = i, Size = UDim2.fromOffset(124, 136) })
						local img = Instance.new("ImageLabel")
						img.BackgroundTransparency = 1 img.Size = UDim2.fromOffset(78, 78) img.Position = UDim2.new(0.5, -39, 0, 8) img.ScaleType = Enum.ScaleType.Fit
						img.Image = cfg.Icons[v] or "" img.Parent = tile
						if cfg.Crossed and cfg.Crossed[v] then -- red "no entry" sign over the icon (ring + slash), like the game's own ineligible mark
							local red = Color3.fromRGB(235, 64, 64)
							local ring = Instance.new("Frame") ring.Name = "Banned" ring.BackgroundTransparency = 1 ring.AnchorPoint = Vector2.new(0.5, 0.5)
							ring.Position = UDim2.new(0.5, 0, 0, 47) ring.Size = UDim2.fromOffset(70, 70) ring.ZIndex = 3
							local rc = Instance.new("UICorner") rc.CornerRadius = UDim.new(1, 0) rc.Parent = ring
							local rs = Instance.new("UIStroke") rs.Color = red rs.Thickness = 6 rs.Parent = ring
							local bar = Instance.new("Frame") bar.BackgroundColor3 = red bar.BorderSizePixel = 0 bar.AnchorPoint = Vector2.new(0.5, 0.5)
							bar.Position = UDim2.fromScale(0.5, 0.5) bar.Size = UDim2.new(0, 6, 1, 0) bar.Rotation = -45 bar.ZIndex = 3 bar.Parent = ring
							ring.Parent = tile
						end
						KLabel(scope, { role = "body", size = 17, min_size = 11, text = tc((cfg.Labels and cfg.Labels[v]) or v), no_translate = true, Position = UDim2.new(0, 4, 0, 90), Size = UDim2.new(1, -8, 0, 40), TextXAlignment = Enum.TextXAlignment.Center }).Parent = tile
						local hit = Instance.new("TextButton") hit.Text = "" hit.BackgroundTransparency = 1 hit.Size = UDim2.fromScale(1, 1) hit.ZIndex = 5 hit.Parent = tile
						hit.Activated:Connect(function() o:SetValue(v) end)
						tile.Parent = tilesCard
					end
					tilesCard.Parent = box._parent
					KLabel(scope, { role = "heading", size = 22, text = shownName, no_translate = true, AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -20, 0.5, 0), Size = UDim2.fromOffset(300, 34), TextXAlignment = Enum.TextXAlignment.Right }).Parent = holder
					paintSel()
					return
				end
				local opts = {}
				for _, v in values do table.insert(opts, { value = v, label = tc(v), no_translate = true }) end
				if #opts > 8 then -- the game's popup list is as tall as every option and its rows cannot be clicked past the window; long lists (raid tiers) open as a scrolling card under the row instead, like the multi dropdown
					local btn = K.Button(scope, {
						Name = "Pick", size_variant = "small", label_text = shownName, label_no_translate = true, reactive_theme = K.ButtonThemes.getReactive(scope, "dark_grey"),
						AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -20, 0.5, 0), Size = UDim2.fromOffset(280, 44),
						on_activate = function() setPick(not pickCard.Visible) end,
					})
					btn.Parent = holder
					paintSel()
					return
				end
				local dd = K.Dropdown(scope, {
					Name = "Choice", options = opts, value = state, on_change = function(v) o:SetValue(v) end, is_open_output = open,
					AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -20, 0.5, 0), Size = UDim2.fromOffset(280, 44),
				})
				dd.Parent = holder
			end
		else
			local summary = scope:Value("")
			local function refreshSummary()
				local names = {}
				for _, v in values do if o.Value[v] then names[#names + 1] = v end end
				summary:set(#names == 0 and "None" or (#names <= 2 and tc(table.concat(names, ", ")) or (#names .. " Selected")))
			end
			local listFrame
			local listCard = K.Card(scope, { Name = "Options", variant = "empty", LayoutOrder = nextOrder(), Size = UDim2.new(1, 0, 0, 0), Visible = false })
				listCard.Parent = box._parent -- was never parented, so the tick list of every multi dropdown (Raid Shop items) never showed
			local search = ""
			local function rebuildList()
				if listFrame then listFrame:Destroy() end
				listFrame = Instance.new("ScrollingFrame")
				listFrame.Name = "Options" listFrame.BackgroundTransparency = 1 listFrame.BorderSizePixel = 0
				listFrame.ScrollBarThickness = 4 listFrame.AutomaticCanvasSize = Enum.AutomaticSize.Y listFrame.CanvasSize = UDim2.new()
				listFrame.Position = UDim2.fromOffset(12, 8) listFrame.Size = UDim2.new(1, -24, 1, -16)
				local ll = Instance.new("UIListLayout") ll.Padding = UDim.new(0, 4) ll.Parent = listFrame
				for i, v in values do
					if search == "" or v:lower():find(search, 1, true) then
						local r = Instance.new("TextButton")
						r.Text = "" r.BackgroundTransparency = 1 r.Size = UDim2.new(1, -8, 0, 36) r.LayoutOrder = i
						local ticked = scope:Value(o.Value[v] == true)
						K.TickBox(scope, { Name = "Tick", ticked = ticked, size = 28, AnchorPoint = Vector2.new(0, 0.5), Position = UDim2.new(0, 4, 0.5, 0) }).Parent = r
						KLabel(scope, { Name = "Name", role = "body", size = 20, text = tc(v), no_translate = true, Position = UDim2.new(0, 44, 0, 0), Size = UDim2.new(1, -50, 1, 0), TextXAlignment = Enum.TextXAlignment.Left }).Parent = r
						r.Activated:Connect(function()
							local nv = table.clone(o.Value)
							nv[v] = (not nv[v]) or nil
							o:SetValue(nv)
							ticked:set(nv[v] == true)
						end)
						r.Parent = listFrame
					end
				end
				listFrame.Parent = listCard
			end
			local expanded = false
			local function setExpanded(e)
				expanded = e
				open:set(e)
				listCard.Size = UDim2.new(1, 0, 0, math.max(1, math.min(#values, 7)) * 40 + 16)
				listCard.Visible = e
				if e then rebuildList() elseif listFrame then listFrame:Destroy() listFrame = nil end
			end
			function o:SetValue(v)
				v = norm(v)
				self.Value = v
				refreshSummary()
				self:_fire()
			end
			function build()
				holder:ClearAllChildren()
				refreshSummary()
				K.Button(scope, {
					Name = "Multi", size_variant = "small", label_text = summary, label_no_translate = true, reactive_theme = K.ButtonThemes.getReactive(scope, "dark_grey"),
					AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -20, 0.5, 0), Size = UDim2.fromOffset(280, 44),
					on_activate = function() setExpanded(not expanded) end,
				}).Parent = holder
			end
		end
		function o:SetValues(v)
			values = table.clone(v or {})
			self.Values = values
			if multi then
				local keep = {}
				for _, x in values do if self.Value[x] then keep[x] = true end end
				self.Value = keep
			elseif not table.find(values, self.Value) then
				self.Value = nil
			end
			build()
		end
		function o:SetVisible(v) card.Visible = v end
		build()
		return o
	end

	-- Rarity-sectioned tick grid, same layout as the game's Auto-Reroll popup (rarity heading + "All" tick, then icon / name / tick cells).
	-- cfg.Groups = { { title = "Cosmic", items = { { label = "Champion", icon = "rbxassetid://..." } } } }, highest first. Behaves as a Multi dropdown (Value = { [label] = true }),
	-- so saving and acx.luau's option reads need nothing new. o:SetGroups(groups) rebuilds it when the list changes.
	local function traitGridWidget(box, idx, cfg)
		local o = register(Lib.Options, idx, { Type = "Dropdown", Multi = true, Values = {}, Value = {}, Callback = cfg.Callback, Text = cfg.Text })
		local card = K.Card(scope, { Name = "TraitGrid", variant = "empty", LayoutOrder = nextOrder(), Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y })
		local body = Instance.new("Frame")
		body.Name = "Body" body.BackgroundTransparency = 1 body.Size = UDim2.new(1, 0, 0, 0) body.AutomaticSize = Enum.AutomaticSize.Y
		local bl = Instance.new("UIListLayout") bl.Padding = UDim.new(0, 12) bl.SortOrder = Enum.SortOrder.LayoutOrder bl.Parent = body
		local bp = Instance.new("UIPadding") bp.PaddingTop = UDim.new(0, 12) bp.PaddingBottom = UDim.new(0, 12) bp.PaddingLeft = UDim.new(0, 12) bp.PaddingRight = UDim.new(0, 12) bp.Parent = body
		body.Parent = card
		card.Parent = box._parent
		local ticks, alls = {}, {} -- label -> tick state; group -> { labels, state }
		local function paint()
			for label, st in ticks do st:set(o.Value[label] == true) end
			for _, g in alls do
				local all = #g.labels > 0
				for _, l in g.labels do if not o.Value[l] then all = false break end end
				g.state:set(all)
			end
		end
		local function norm(d)
			local r = {}
			if type(d) == "table" then
				for k, v in d do
					if type(k) == "number" then r[v] = true elseif v then r[k] = true end
				end
			end
			return r
		end
		function o:SetValue(v)
			self.Value = norm(v)
			paint()
			self:_fire()
		end
		local function flip(labels, on)
			local nv = table.clone(o.Value)
			for _, l in labels do nv[l] = on or nil end
			o:SetValue(nv)
		end
		function o:SetGroups(groups)
			for _, c in body:GetChildren() do if c:IsA("Frame") then c:Destroy() end end -- sections only: the layout and padding stay
			ticks, alls = {}, {}
			local flat, keep = {}, {}
			for gi, grp in groups do
				local labels = {}
				for _, it in grp.items do labels[#labels + 1] = it.label flat[#flat + 1] = it.label if o.Value[it.label] then keep[it.label] = true end end
				local sec = Instance.new("Frame")
				sec.Name = "Section" sec.BackgroundTransparency = 1 sec.LayoutOrder = gi sec.Size = UDim2.new(1, 0, 0, 0) sec.AutomaticSize = Enum.AutomaticSize.Y
				local sl = Instance.new("UIListLayout") sl.Padding = UDim.new(0, 6) sl.SortOrder = Enum.SortOrder.LayoutOrder sl.Parent = sec
				local head = Instance.new("TextButton")
				head.Name = "Head" head.Text = "" head.BackgroundTransparency = 1 head.LayoutOrder = 1 head.Size = UDim2.new(1, 0, 0, 40)
				KLabel(scope, { Name = "Title", role = "heading", size = 26, min_size = 16, text = tc(grp.title), no_translate = true, Position = UDim2.fromOffset(0, 0), Size = UDim2.new(0.6, 0, 1, 0), TextXAlignment = Enum.TextXAlignment.Left }).Parent = head
				KLabel(scope, { Name = "All", role = "caption", size = 20, min_size = 12, text = "All", no_translate = true, AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -40, 0.5, 0), Size = UDim2.fromOffset(60, 30), TextXAlignment = Enum.TextXAlignment.Right }).Parent = head
				local allState = scope:Value(false)
				local rec = { labels = labels, state = allState }
				alls[gi] = rec
				K.TickBox(scope, { Name = "AllTick", ticked = allState, size = 28, AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -4, 0.5, 0) }).Parent = head
				head.Activated:Connect(function() flip(labels, not peek(allState)) end)
				head.Parent = sec
				local grid = Instance.new("Frame")
				grid.Name = "Cells" grid.BackgroundTransparency = 1 grid.LayoutOrder = 2 grid.Size = UDim2.new(1, 0, 0, 0) grid.AutomaticSize = Enum.AutomaticSize.Y
				local gl = Instance.new("UIGridLayout") gl.CellSize = UDim2.new(1 / 3, -8, 0, 48) gl.CellPadding = UDim2.fromOffset(8, 6) gl.SortOrder = Enum.SortOrder.LayoutOrder gl.Parent = grid
				for i, it in grp.items do
					local cell = Instance.new("TextButton")
					cell.Name = "Cell" cell.Text = "" cell.BackgroundTransparency = 1 cell.LayoutOrder = i
					if it.icon then
						local img = Instance.new("ImageLabel")
						img.BackgroundTransparency = 1 img.Image = it.icon img.Size = UDim2.fromOffset(34, 34) img.AnchorPoint = Vector2.new(0, 0.5) img.Position = UDim2.new(0, 0, 0.5, 0) img.ScaleType = Enum.ScaleType.Fit
						img.Parent = cell
					end
					KLabel(scope, { Name = "Name", role = "body", size = 20, min_size = 11, text = it.label, no_translate = true, Position = UDim2.fromOffset(40, 0), Size = UDim2.new(1, -78, 1, 0), TextXAlignment = Enum.TextXAlignment.Left }).Parent = cell
					local st = scope:Value(o.Value[it.label] == true)
					ticks[it.label] = st
					K.TickBox(scope, { Name = "Tick", ticked = st, size = 28, AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, -2, 0.5, 0) }).Parent = cell
					cell.Activated:Connect(function() flip({ it.label }, not o.Value[it.label]) end)
					cell.Parent = grid
				end
				grid.Parent = sec
				sec.Parent = body
			end
			self.Values = flat
			self.Value = keep
			paint()
		end
		if cfg.Groups then o:SetGroups(cfg.Groups) end
		function o:SetVisible(v) card.Visible = v end
		return o
	end

	-- Champion picker: a button that opens the game's own "Choose Champion" popup (ChampionSelectionPopup, the one the Trait Machine uses) over our window.
	-- Value is the champion uid (nil = none). cfg.Describe(uid) -> the button text. Type stays "Dropdown" so saving needs nothing new.
	local pickerGui
	local function championPickerWidget(box, idx, cfg)
		local card = cfg.Card or newRow(box._parent, cfg.Text, cfg.Tooltip, 150, 200) -- cfg.Card/Pos/UnitSize/BtnSize/Empty: one cell of a team row (several pickers side by side)
		local pAnchor, pPos = cfg.Anchor or Vector2.new(1, 0.5), cfg.Pos or UDim2.new(1, -20, 0.5, 0)
		local unitSize, btnSize, emptyText = cfg.UnitSize or 120, cfg.BtnSize or UDim2.fromOffset(300, 44), cfg.Empty or "Choose a Champion"
		local o = register(Lib.Options, idx, { Type = "Dropdown", Multi = false, Values = {}, Value = nil, Text = cfg.Text })
		local isOpen = scope:Value(false)
		local sel = scope:Value(nil)
		local shown = scope:Value(emptyText)
		local pickBtn, unitCard, unitHit -- the button (nothing chosen yet) or the chosen unit's own card, with a click layer over it
		local function show()
			shown:set(tc((o.Value and cfg.Describe and cfg.Describe(o.Value)) or emptyText))
			if unitCard then unitCard:Destroy() unitCard = nil end
			local data = o.Value and cfg.GetChampion and cfg.GetChampion(o.Value)
			if data then
				local okc, res = pcall(K.Pick.Box, scope, { Name = "Unit", show_tooltip = false, interactable = false, enable_interaction_scale = false,
					AnchorPoint = pAnchor, Position = pPos, Size = UDim2.fromOffset(unitSize, unitSize), champion_data = data })
				if okc then unitCard = res unitCard.Parent = card else log("ERROR native champion card", tostring(res)) end
			end
			if pickBtn then pickBtn.Visible = unitCard == nil end
			if unitHit then unitHit.Visible = unitCard ~= nil end
		end
		function o:SetValue(v)
			if type(v) ~= "string" then v = nil end
			if v == self.Value then return end
			self.Value = v
			sel:set(v)
			show()
			self:_fire()
		end
		function o:SetValues() end -- the popup lists the account's champions itself
		function o:Redraw() show() end
		local takenV = scope:Value({}) -- uids another slot already holds (cfg.Taken): shown highlighted and not selectable
		local function openPopup() takenV:set(cfg.Taken and cfg.Taken(idx) or {}) isOpen:set(true) end
		local function choose(uid)
			if type(uid) == "string" and not peek(takenV)[uid] then o:SetValue(uid) end
			isOpen:set(false)
		end
		local popup = K.Pick.Popup(scope, {
			ZIndex = 100, title_text = "Choose Champion", subtitle_text = cfg.Subtitle or "Select a champion", is_open = isOpen,
			accent = K.Accents.get("TraitReroll"),
			resource_data = K.Pick.CDS.Fusion.Champions, tooltip_entries = K.Pick.CDS.Fusion.ChampionEntries,
			highlighted_uids = scope:Computed(function(use) local u = use(sel) return u and { u } or {} end),
			-- a champion another slot holds is dimmed with a reason and cannot be picked (the game's own can_select / ineligible_reasons)
			can_select = function(use, uid) if use(takenV)[uid] then return false, "Already in this team" end return true, nil end,
			pinned_uid = sel,
			actions = { { label = "Select", color = Color3.fromRGB(60, 190, 90), can_activate = function(uid) return uid ~= nil and not peek(takenV)[uid] end, on_activate = choose } },
			on_double_clicked = choose,
			on_close = function() isOpen:set(false) end,
		})
		if not pickerGui then -- one scaled ScreenGui above the window holds every picker popup
			pickerGui = K.Pick.AutoScale(scope, { Name = "ZenoPicker", DisplayOrder = 30, IgnoreGuiInset = true, [Children] = {} })
			pickerGui.Parent = LP:WaitForChild("PlayerGui")
			Lib:OnUnload(function() pickerGui:Destroy() pickerGui = nil end)
		end
		popup.Parent = pickerGui
		pickBtn = K.Button(scope, {
			Name = "Pick", size_variant = "small", label_text = shown, label_no_translate = true, reactive_theme = K.ButtonThemes.getReactive(scope, "dark_grey"),
			AnchorPoint = pAnchor, Position = pPos, Size = btnSize,
			on_activate = openPopup,
		})
		pickBtn.Parent = card
		unitHit = Instance.new("TextButton") -- a click on the unit's card opens the popup, like the game's own "Select a Champion"
		unitHit.Name = "UnitHit" unitHit.Text = "" unitHit.BackgroundTransparency = 1 unitHit.AnchorPoint = pAnchor unitHit.Position = pPos
		unitHit.Size = UDim2.fromOffset(unitSize, unitSize) unitHit.ZIndex = 20 unitHit.Visible = false
		unitHit.Activated:Connect(openPopup)
		unitHit.Parent = card
		show()
		function o:SetVisible(v) card.Visible = v end
		return o
	end

	-- Slot picker: one tile per trait slot showing that slot's current trait (icon + name), selectable like a dropdown. Value "Slot 1" / "Slot 2" (Type stays "Dropdown" for saving).
	-- cfg.Describe(slot "1"|"2") -> { icon, name, locked }; call o:Redraw() when the champion or its traits change. A locked slot cannot be selected.
	local function slotPickerWidget(box, idx, cfg)
		local slots = { "Slot 1", "Slot 2" }
		newRow(box._parent, cfg.Text, cfg.Tooltip, nil, 20)
		local o = register(Lib.Options, idx, { Type = "Dropdown", Multi = false, Values = slots, Value = slots[1], Text = cfg.Text })
		local tilesCard = K.Card(scope, { Name = "Slots", variant = "empty", LayoutOrder = nextOrder(), Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y })
		local g = Instance.new("UIGridLayout") g.CellSize = UDim2.new(0.5, -12, 0, 150) g.CellPadding = UDim2.fromOffset(12, 10) g.SortOrder = Enum.SortOrder.LayoutOrder g.Parent = tilesCard
		local pd = Instance.new("UIPadding") pd.PaddingTop = UDim.new(0, 12) pd.PaddingBottom = UDim.new(0, 12) pd.PaddingLeft = UDim.new(0, 12) pd.PaddingRight = UDim.new(0, 12) pd.Parent = tilesCard
		local tiles = {}
		for i, v in slots do
			local st = scope:Value(o.Value == v)
			local nameV = scope:Value("")
			local tile = K.Card(scope, { Name = "Tile", variant = "card", selected = st, LayoutOrder = i, Size = UDim2.new(0.5, -12, 0, 150) })
			KLabel(scope, { role = "heading", size = 20, min_size = 12, text = v, no_translate = true, Position = UDim2.fromOffset(0, 6), Size = UDim2.new(1, 0, 0, 24), TextXAlignment = Enum.TextXAlignment.Center }).Parent = tile
			local img = Instance.new("ImageLabel")
			img.BackgroundTransparency = 1 img.Size = UDim2.fromOffset(64, 64) img.Position = UDim2.new(0.5, -32, 0, 34) img.ScaleType = Enum.ScaleType.Fit img.Parent = tile
			KLabel(scope, { role = "body", size = 18, min_size = 11, text = nameV, no_translate = true, Position = UDim2.new(0, 4, 0, 102), Size = UDim2.new(1, -8, 0, 40), TextXAlignment = Enum.TextXAlignment.Center }).Parent = tile
			local hit = Instance.new("TextButton") hit.Text = "" hit.BackgroundTransparency = 1 hit.Size = UDim2.fromScale(1, 1) hit.ZIndex = 5 hit.Parent = tile
			hit.Activated:Connect(function() o:SetValue(v) end)
			tile.Parent = tilesCard
			tiles[v] = { st = st, name = nameV, img = img, locked = false }
		end
		tilesCard.Parent = box._parent
		local function paint() for v, t in tiles do t.st:set(o.Value == v) end end
		function o:SetValue(v)
			if type(v) == "number" then v = slots[v] end
			if not tiles[v] or v == self.Value or tiles[v].locked then return end
			self.Value = v
			paint()
			self:_fire()
		end
		function o:SetValues() end
		function o:Redraw()
			for i, v in slots do
				local t = tiles[v]
				local d = cfg.Describe and cfg.Describe(tostring(i)) or {}
				t.locked = d.locked == true
				t.img.Image = d.icon or ""
				t.img.ImageTransparency = t.locked and 0.65 or 0
				t.name:set(tc(d.name or "Empty"))
			end
		end
		function o:SetVisible(v) tilesCard.Visible = v end
		o:Redraw()
		return o
	end

	local function passthroughWidget(box, idx, cfg)
		local f = Instance.new("Frame")
		f.Name = tostring(idx) f.BackgroundTransparency = 1 f.LayoutOrder = nextOrder() f.Size = UDim2.new(1, 0, 0, cfg.Height or 100)
		cfg.Instance.Parent = f
		f.Parent = box._parent
		return { Type = "Passthrough", Instance = f }
	end


	-- Numbered priority list (same job as acx.luau's Obsidian rankList): o.items = { {key,text} } default order; o.get() saved keys; o.set(keys) saves.
	local function rankWidget(box, id, o)
		local byKey = {}
		for _, it in o.items do byKey[it.key] = it end
		local function order()
			local out, seen = {}, {}
			for _, k in o.get() or {} do if byKey[k] and not seen[k] then seen[k] = true out[#out + 1] = k end end
			for _, it in o.items do if not seen[it.key] then out[#out + 1] = it.key end end
			return out
		end
		local holder = Instance.new("Frame")
		holder.Name = tostring(id) holder.BackgroundTransparency = 1 holder.LayoutOrder = nextOrder() holder.Size = UDim2.new(1, 0, 0, #o.items * 52)
		local ll = Instance.new("UIListLayout") ll.Padding = UDim.new(0, 6) ll.SortOrder = Enum.SortOrder.LayoutOrder ll.Parent = holder
		holder.Parent = box._parent
		local rows = {}
		local refresh
		local function moveTo(k, to)
			local keys = order()
			to = math.clamp(math.floor(to), 1, #keys)
			if to ~= k then table.insert(keys, to, table.remove(keys, k)) o.set(keys) end
			refresh()
		end
		for i, it in o.items do
			local card = K.Card(scope, { Name = "Rank", variant = "empty", LayoutOrder = i, Size = UDim2.new(1, 0, 0, 46) })
			local num = scope:Value("")
			local name = scope:Value("")
			KLabel(scope, { role = "heading", size = 22, text = num, no_translate = true, Position = UDim2.fromOffset(14, 0), Size = UDim2.fromOffset(40, 46) }).Parent = card
			KLabel(scope, { role = "body", size = 22, text = name, no_translate = true, Position = UDim2.fromOffset(64, 0), Size = UDim2.new(1, -200, 1, 0), TextXAlignment = Enum.TextXAlignment.Left }).Parent = card
			local r = { k = i, num = num, name = name }
			for n, d in { { "^", -1, -118 }, { "v", 1, -58 } } do
				K.Button(scope, {
					Name = n == 1 and "Up" or "Down", size_variant = "small", label_text = d[1], label_no_translate = true, reactive_theme = K.ButtonThemes.getReactive(scope, "dark_grey"),
					AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, d[3] + 52, 0.5, 0), Size = UDim2.fromOffset(52, 36),
					on_activate = function() moveTo(r.k, r.k + d[2]) end,
				}).Parent = card
			end
			card.Parent = holder
			rows[i] = r
		end
		function refresh()
			local keys = order()
			for i, key in keys do
				rows[i].key = key
				rows[i].num:set(tostring(i))
				rows[i].name:set(tc(byKey[key].text))
			end
		end
		refresh()
		return { Refresh = refresh }
	end

	local function newBox(tabContent, title, icon, base)
		local frame = Instance.new("Frame")
		frame.Name = tostring(title) frame.BackgroundTransparency = 1 frame.Size = UDim2.new(1, -8, 0, 0) frame.AutomaticSize = Enum.AutomaticSize.Y
		frame.LayoutOrder = base + nextOrder()
		local fl = Instance.new("UIListLayout") fl.Padding = UDim.new(0, 8) fl.SortOrder = Enum.SortOrder.LayoutOrder fl.Parent = frame
		frame.Parent = tabContent
		local box = { _parent = frame }
		local head = K.SectionHeading(scope, { Name = "Section", title = tc(title), LayoutOrder = nextOrder() })
		head.Parent = frame
		function box:AddToggle(idx, cfg) return toggleWidget(self, idx, cfg or {}) end
		function box:AddSlider(idx, cfg) return sliderWidget(self, idx, cfg) end
		function box:AddDropdown(idx, cfg) return dropdownWidget(self, idx, cfg) end
		function box:AddInput(idx, cfg) return inputWidget(self, idx, cfg or {}) end
		function box:AddButton(a, b) return buttonWidget(self, a, b) end
		function box:AddLabel(a, b) return labelWidget(self, a, b) end
		function box:AddDivider() return {} end
		function box:AddUIPassthrough(idx, cfg) return passthroughWidget(self, idx, cfg) end
		function box:AddRankList(idx, o) return rankWidget(self, idx, o) end
		function box:AddTraitGrid(idx, cfg) return traitGridWidget(self, idx, cfg or {}) end
		function box:AddSlotPicker(idx, cfg) return slotPickerWidget(self, idx, cfg or {}) end
		if K.Pick then function box:AddChampionPicker(idx, cfg) return championPickerWidget(self, idx, cfg or {}) end end
		-- AddTeamRow(prefix, cfg): cfg.Slots pickers ("<prefix>1".."<prefix>N") in ONE row, side by side; cfg.Taken(idx) -> set of uids held by the other slots
		if K.Pick then function box:AddTeamRow(prefix, cfg)
			local n = cfg.Slots or 5
			local card = newRow(self._parent, nil, nil, 150, 0)
			for i = 1, n do
				local c = table.clone(cfg)
				c.Card, c.Anchor, c.Pos, c.UnitSize, c.BtnSize, c.Empty = card, Vector2.new(0.5, 0.5), UDim2.new((i - 0.5) / n, 0, 0.5, 0), 110, UDim2.new(1 / n, -14, 0, 110), "Empty"
				c.Text = (cfg.Text or "Team") .. " " .. i
				championPickerWidget(self, prefix .. i, c)
			end
			return card
		end end
		return box
	end

	-- ===== window =====
	local Window = {}
	-- the game's tab bar only draws icons when EVERY tab has one, so each tab gets one of the game's own icons (an unknown tab gets the placeholder)
	local TAB_ICONS = { Farm = { "Quests", "EnemiesDefeated" }, Priority = { "Actions", "Pin" }, Raid = { "Quests", "WeeklyRaid" }, Tower = { "Windows", "Tower" }, Party = { "Quests", "ChampionsDiscovered" },
		Shops = { "Windows", "Store" }, Summon = { "Windows", "Summon" }, Teams = { "Inventory", "Teams" }, Quests = { "Windows", "Quests" }, Units = { "Windows", "Inventory" },
		Misc = { "Windows", "Crafting" }, Discord = { "Windows", "Updates" }, Settings = { "Windows", "Settings" } }
	local function tabIcon(name)
		local ref = TAB_ICONS[name]
		local ok, v = pcall(function() return K.Icons[ref[1]][ref[2]] end)
		return ok and v or K.Icons.Placeholder
	end
	function Window:AddTab(name, icon)
		local content = Instance.new("ScrollingFrame")
		content.Name = name content.BackgroundTransparency = 1 content.BorderSizePixel = 0
		content.ScrollBarThickness = 6 content.AutomaticCanvasSize = Enum.AutomaticSize.Y content.CanvasSize = UDim2.new()
		content.Size = UDim2.new(1, 0, 1, 0) content.Visible = false
		local ll = Instance.new("UIListLayout") ll.Padding = UDim.new(0, 10) ll.SortOrder = Enum.SortOrder.LayoutOrder ll.Parent = content
		local pad = Instance.new("UIPadding") pad.PaddingTop = UDim.new(0, 8) pad.PaddingBottom = UDim.new(0, 24) pad.PaddingLeft = UDim.new(0, 4) pad.Parent = content
		tabFrames[name] = content
		if Lib._area then content.Parent = Lib._area end -- the shell builds its content when first opened, which may be before the tabs exist
		local list = table.clone(peek(tabsState))
		table.insert(list, { id = name, label = tc(name), icon = tabIcon(name) })
		tabsState:set(table.freeze(list))
		if peek(selTab) == "" then selTab:set(name) end
		task.defer(function() if Lib._show then Lib._show() end end)
		local Tab = { Name = name, Groupboxes = {}, Tabboxes = {} }
		function Tab:AddLeftGroupbox(t, i) return newBox(content, t, i, 0) end
		function Tab:AddRightGroupbox(t, i) return newBox(content, t, i, 100000) end
		Lib.Tabs[name] = Tab
		return Tab
	end

	function Lib:CreateWindow(cfg)
		local winTitle = cfg and cfg.Title or "Menu"
		local function build_content(s)
			local root = Instance.new("Frame")
			root.Name = "Body" root.BackgroundTransparency = 1 root.Size = UDim2.fromScale(1, 1)
			local bar = K.TabBar(s, {
				Name = "Sections", direction = "vertical", tab_width = 204, gap = 12, ZIndex = 3, tabs = tabsState, selected = selTab,
				on_select = function(id) selTab:set(id) end, Position = UDim2.new(0, 8, 0, 14),
			})
			-- the tab list scrolls when there are more tabs than the window is tall
			local sf = Instance.new("ScrollingFrame")
			sf.Name = "TabScroll" sf.BackgroundTransparency = 1 sf.BorderSizePixel = 0 sf.Size = UDim2.new(0, 228, 1, 0)
			sf.AutomaticCanvasSize = Enum.AutomaticSize.Y sf.CanvasSize = UDim2.new() sf.ScrollBarThickness = 4 sf.ScrollingDirection = Enum.ScrollingDirection.Y
			sf.Parent = root
			local pad = Instance.new("UIPadding") pad.PaddingBottom = UDim.new(0, 14) pad.Parent = sf
			bar.Parent = sf
			local area = Instance.new("Frame")
			area.Name = "Area" area.BackgroundTransparency = 1 area.Position = UDim2.new(0, 232, 0, 0) area.Size = UDim2.new(1, -240, 1, 0) area.ClipsDescendants = true
			area.Parent = root
			Lib._area = area
			for _, f in tabFrames do f.Parent = area end
			local function show() for n, f in tabFrames do f.Visible = (n == peek(selTab)) end end
			show()
			s:Observer(selTab):onChange(show)
			Lib._show = show
			return { root }
		end
		local win = K.WindowShell(scope, {
			Name = "ZenoWindow", title = tc(winTitle), is_open = isOpen, accent = K.Accents.get("Settings"), icon = K.Icons.Windows.Settings,
			on_close = function() isOpen:set(false) end, build_content = build_content,
		})
		win.Parent = gui
		gui.Parent = LP:WaitForChild("PlayerGui")
		if cfg and cfg.AutoShow then isOpen:set(true) end
		Lib.Window = Window
		return Window
	end

	function Lib:Toggle(v)
		if v == nil then v = not peek(isOpen) end
		isOpen:set(v and true or false)
	end

	-- toast: a small game-style card at the top centre
	function Lib:Notify(a, b)
		local text = type(a) == "table" and (a.Description or a.Title or "") or (a or "")
		safe("notify", function()
			local card = K.Card(scope, { Name = "Toast", variant = "empty", AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, 90), Size = UDim2.fromOffset(520, 56) })
			KLabel(scope, { role = "body", size = 20, text = tostring(text), no_translate = true, Size = UDim2.new(1, -24, 1, 0), Position = UDim2.fromOffset(12, 0), TextXAlignment = Enum.TextXAlignment.Center }).Parent = card
			card.Parent = gui
			task.delay(tonumber(type(a) == "table" and a.Time or b) or 4, function() card:Destroy() end)
		end)
	end

	table.insert(conns, UIS.InputBegan:Connect(function(i, gp)
		if gp or i.UserInputType ~= Enum.UserInputType.Keyboard then return end
		local k = Lib.ToggleKeybind
		if k and k.Value and i.KeyCode.Name == k.Value then Lib:Toggle() end
	end))

	function Lib:Unload()
		if self.Unloaded then return end
		self.Unloaded = true
		for _, f in self._unload do pcall(f) end
		for _, c in conns do c:Disconnect() end
		pcall(function() isOpen:set(false) end)
		task.delay(0.4, function() pcall(Fusion.doCleanup, scope) gui:Destroy() end)
	end

	return Lib
end
