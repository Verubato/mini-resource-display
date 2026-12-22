-- Exercises how Config.lua wires the settings panel to the framework: the Shield tab's
-- divider, the Misc tab's control order, and the reset button. Spies patched onto
-- addon.Framework before login capture what Config.lua passes the framework, since the
-- panel's own controls are local to Config:Init and not otherwise reachable from a test.

local fw = require("TestFramework")
local harness = require("AddonHarness")
local WowMock = require("WowMock")

---Wraps a framework function so every call is recorded, in the single shared order list,
---before running the real one. A per-kind list alone can't prove one call came before
---another made through a different function.
---@param framework table
---@param name string
---@param order table[] shared across every spied function
---@return table[] calls this function's own calls, in the same relative order
local function Spy(framework, name, order)
	local calls = {}
	local original = framework[name]

	framework[name] = function(self, options)
		calls[#calls + 1] = options
		order[#order + 1] = { Kind = name, Options = options }

		local result = original(self, options)
		order[#order].Result = result

		return result
	end

	return calls
end

---Loads the addon, spies on the GUI calls Config.lua and PanelHeader make, then logs in so
---Config:Init runs with the spies already in place.
---@param loadOptions table? passed through to the harness, for picking a class
local function BuildContext(loadOptions)
	local context = harness.Load("MiniResourceDisplay", loadOptions)
	local framework = context.Addon.Framework
	local order = {}

	local spies = {
		Order = order,
		PanelHeader = Spy(framework, "PanelHeader", order),
		Divider = Spy(framework, "Divider", order),
		Checkbox = Spy(framework, "Checkbox", order),
		Slider = Spy(framework, "Slider", order),
		Button = Spy(framework, "Button", order),
		ColorSwatch = Spy(framework, "ColorSwatch", order),
		Dropdown = Spy(framework, "Dropdown", order),
	}

	harness.Login(context)

	return context, spies
end

---The player's health bar is the first StatusBar this display parents to its container.
---@return table?
local function FindHealthBar()
	local container = _G["MiniResourceDisplayFrame"]

	if not container then
		return nil
	end

	for _, frame in ipairs(WowMock.Frames) do
		if frame:GetObjectType() == "StatusBar" and frame:GetParent() == container then
			return frame
		end
	end
end

---Finds the single PanelHeader call for the given title, nil for the main panel's own header.
local function FindHeader(calls, title)
	for _, options in ipairs(calls) do
		if options.Title == title then
			return options
		end
	end

	return nil
end

---The Texture control is created before any other dropdown, so the first frame in WowMock.Frames
---that carries a menu generator is its own.
---@return table?
local function FindTextureDropdown()
	for _, frame in ipairs(WowMock.Frames) do
		if frame.__menuGenerator then
			return frame
		end
	end
end

---Every row's label, keyed by the value it sets. A label carries its own texture escape, so
---this is where the swatch shows up rather than on any region.
---@param dd table
---@return table<any, string>
local function MenuLabels(dd)
	local labels = {}
	local description = setmetatable({}, {
		__index = function()
			return function() end
		end,
	})

	description.CreateRadio = function(_, label, _, _, value)
		labels[value] = label
	end

	dd.__menuGenerator(dd, description)

	return labels
end

fw.describe("Config panel: Shield tab", function()
	fw.it("labels the header's own divider Settings", function()
		local _, spies = BuildContext()
		local shieldHeader = FindHeader(spies.PanelHeader, "Shield")

		fw.not_nil(shieldHeader, "Shield PanelHeader call")
		fw.eq(shieldHeader.Divider, "Settings", "Shield divider label")
	end)

	fw.it("no longer draws its own separate Colour & Opacity divider", function()
		local _, spies = BuildContext()

		for _, options in ipairs(spies.Divider) do
			fw.neq(options.Text, "Colour & Opacity", "stray Shield divider")
		end
	end)
end)

fw.describe("Config panel: Misc tab", function()
	fw.it("creates the hide text suffix checkbox before the opacity slider", function()
		local _, spies = BuildContext()
		local miscHeader = FindHeader(spies.PanelHeader, "Misc")
		local checkboxIndex, sliderIndex

		for i, entry in ipairs(spies.Order) do
			if entry.Options.Parent == miscHeader.Parent then
				if entry.Kind == "Checkbox" and entry.Options.LabelText == "Hide text suffix" then
					checkboxIndex = i
				elseif entry.Kind == "Slider" then
					sliderIndex = i
				end
			end
		end

		fw.not_nil(checkboxIndex, "hide text suffix checkbox")
		fw.not_nil(sliderIndex, "out of combat opacity slider")
		fw.truthy(checkboxIndex < sliderIndex, "checkbox created before the slider")
	end)
end)

fw.describe("Background opacity", function()
	local function FindSlider(spies)
		for _, options in ipairs(spies.Slider) do
			if options.LabelText == "Background opacity" then
				return options
			end
		end
	end

	fw.it("puts the slider on the Look & Feel page", function()
		local _, spies = BuildContext()
		local options = FindSlider(spies)

		fw.not_nil(options, "background opacity slider")
		fw.eq(options.Parent.name, "Look & Feel", "slider panel")
	end)

	fw.it("sets the alpha of the bar backgrounds", function()
		local _, spies = BuildContext()

		FindSlider(spies).SetValue(0.4)

		local _, _, _, alpha = FindHealthBar().Background:GetVertexColor()
		fw.eq(alpha, 0.4, "health bar background alpha")
	end)

	fw.it("clamps the saved value to 1", function()
		local _, spies = BuildContext()

		FindSlider(spies).SetValue(1.5)

		fw.eq(MiniResourceDisplayDB.BackgroundOpacity, 1, "saved opacity")
	end)
end)

fw.describe("Border settings", function()
	local function FindSlider(spies, label)
		for _, options in ipairs(spies.Slider) do
			if options.LabelText == label then
				return options
			end
		end
	end

	local function FindDropdown(spies)
		for _, options in ipairs(spies.Dropdown) do
			if options.LabelText == "Border style" then
				return options
			end
		end
	end

	fw.it("puts the style dropdown on the Look & Feel page", function()
		local _, spies = BuildContext()
		local options = FindDropdown(spies)

		fw.not_nil(options, "border style dropdown")
		fw.eq(options.Parent.name, "Look & Feel", "dropdown panel")
	end)

	fw.it("lists None and Pixel first, with LibSharedMedia's own None dropped", function()
		local _, spies = BuildContext()
		local lsm = LibStub("LibSharedMedia-3.0", true)

		lsm:Register("border", "None", "")
		lsm:Register("border", "MiniResourceDisplay Listed Border", "Interface\\AddOns\\Test\\Listed.tga")

		-- Items are filled again each time the page opens.
		local options = FindDropdown(spies)
		options.Parent:Hide()
		options.Parent:Show()

		local items = options.Items
		local noneCount = 0

		for _, name in ipairs(items) do
			if name == "None" then
				noneCount = noneCount + 1
			end
		end

		fw.eq(items[1], "None", "first")
		fw.eq(items[2], "Pixel", "second")
		fw.eq(noneCount, 1, "None appears once")

		local found = false
		for _, name in ipairs(items) do
			found = found or name == "MiniResourceDisplay Listed Border"
		end

		fw.truthy(found, "a registered border is listed")
	end)

	fw.it("sets the saved style and restyles the bars", function()
		local _, spies = BuildContext()

		FindDropdown(spies).SetValue("None")

		fw.eq(_G.MiniResourceDisplayDB.BorderStyle, "None", "saved")
		fw.falsy(FindHealthBar().Border:IsShown(), "hidden without a reload")
	end)

	fw.it("clamps the size to 1 to 5", function()
		local _, spies = BuildContext()
		local options = FindSlider(spies, "Border size")

		options.SetValue(99)
		fw.eq(_G.MiniResourceDisplayDB.BorderSize, 5, "high")

		options.SetValue(0)
		fw.eq(_G.MiniResourceDisplayDB.BorderSize, 1, "low")
	end)

	fw.it("saves the swatch colour and opacity", function()
		local _, spies = BuildContext()
		local swatch

		for _, options in ipairs(spies.ColorSwatch) do
			if options.Parent.name == "Look & Feel" then
				swatch = options
			end
		end

		fw.not_nil(swatch, "swatch")

		swatch.SetValue(0.1, 0.2, 0.3, 0.5)

		fw.eq(_G.MiniResourceDisplayDB.BorderColor[2], 0.2, "green")
		fw.eq(_G.MiniResourceDisplayDB.BorderOpacity, 0.5, "opacity")

		local r, _, _, a = swatch.GetValue()
		fw.eq(r, 0.1, "read back red")
		fw.eq(a, 0.5, "read back opacity")
	end)
end)

fw.describe("Config panel: reset to defaults", function()
	fw.it("puts the reset button on the main header instead of a hand-rolled one", function()
		local context, spies = BuildContext()
		local mainHeader = FindHeader(spies.PanelHeader, nil)

		fw.not_nil(mainHeader, "main PanelHeader call")
		fw.not_nil(mainHeader.Reset, "Reset option")
		fw.eq(type(mainHeader.Reset.OnAccept), "function", "Reset.OnAccept")

		for _, options in ipairs(spies.Button) do
			fw.neq(options.Text, "Reset to defaults", "hand-rolled reset button")
		end

		fw.is_nil(_G.StaticPopupDialogs[context.Name:upper() .. "_RESET_DEFAULTS"], "hand-rolled confirm popup")
	end)

	fw.it("resets saved settings back to their defaults when accepted", function()
		local _, spies = BuildContext()
		local mainHeader = FindHeader(spies.PanelHeader, nil)

		_G.MiniResourceDisplayDB.HideTextSuffix = true

		mainHeader.Reset.OnAccept()

		fw.eq(_G.MiniResourceDisplayDB.HideTextSuffix, false, "HideTextSuffix back to default")
	end)
end)

fw.describe("Texture media subscription", function()
	fw.it("coalesces registrations and reaches the live health bar once a texture arrives late", function()
		local context = harness.Load("MiniResourceDisplay")
		harness.Login(context)

		local healthBar = FindHealthBar()

		fw.not_nil(healthBar, "the player's health bar exists")

		local lsm = LibStub and LibStub("LibSharedMedia-3.0", true)
		fw.not_nil(lsm, "LibSharedMedia resolves under the mock")

		lsm:Register("statusbar", "MiniResourceDisplay Coalesce One", "Interface\\AddOns\\Test\\CoalesceOne.tga")
		lsm:Register("statusbar", "MiniResourceDisplay Coalesce Two", "Interface\\AddOns\\Test\\CoalesceTwo.tga")

		fw.eq(WowMock.RunTimers(), 1, "two registrations in one frame coalesce into a single refresh")

		local textureName = "MiniResourceDisplay Late Texture"
		local texturePath = "Interface\\AddOns\\MiniResourceDisplay\\LateTexture.tga"

		-- Before the name is registered, Fetch answers LibSharedMedia's own default statusbar
		-- rather than nil, which is what the bar draws until the name resolves to something else.
		local fallbackTexture = lsm:Fetch("statusbar", textureName)
		fw.not_nil(fallbackTexture, "LibSharedMedia has a default statusbar to fall back on")

		local previousTexture = _G.MiniResourceDisplayDB.Texture

		-- Mirrors a name saved from a previous session, before this session's texture pack
		-- has registered it.
		_G.MiniResourceDisplayDB.Texture = textureName
		context.Addon:Reload()

		local beforeRegister = healthBar:GetStatusBarTexture()
		fw.eq(beforeRegister and beforeRegister:GetTexture(), fallbackTexture, "the bar starts on the default texture")

		lsm:Register("statusbar", textureName, texturePath)

		local afterRegister = healthBar:GetStatusBarTexture()
		fw.eq(
			afterRegister and afterRegister:GetTexture(),
			fallbackTexture,
			"the registration alone doesn't reach the live bar yet"
		)

		WowMock.RunTimers()

		local afterRefresh = healthBar:GetStatusBarTexture()
		fw.eq(
			afterRefresh and afterRefresh:GetTexture(),
			texturePath,
			"the live bar picks up the texture once the coalesced refresh runs"
		)

		_G.MiniResourceDisplayDB.Texture = previousTexture
	end)
end)

fw.describe("Texture dropdown preview", function()
	fw.it("draws the file a row names rather than the live global override", function()
		local context = harness.Load("MiniResourceDisplay")
		harness.Login(context)

		local lsm = LibStub and LibStub("LibSharedMedia-3.0", true)
		fw.not_nil(lsm, "LibSharedMedia resolves under the mock")

		local overrideName = "MiniResourceDisplay Preview Override"
		local rowName = "MiniResourceDisplay Preview Row"
		local rowPath = "Interface\\AddOns\\Test\\PreviewRow.tga"

		lsm:Register("statusbar", overrideName, "Interface\\AddOns\\Test\\PreviewOverride.tga")
		lsm:Register("statusbar", rowName, rowPath)
		lsm:SetGlobal("statusbar", overrideName)

		local textureDdl = FindTextureDropdown()
		fw.not_nil(textureDdl, "the texture dropdown wires a menu generator")

		local label = MenuLabels(textureDdl)[rowName]

		fw.not_nil(label, "the registered face has a row")
		fw.truthy(label:find(rowPath, 1, true), "the row draws the file it names rather than the global override")
		fw.truthy(label:find(rowName, 1, true), "the row still reads as its own name")
	end)

	fw.it("carries a texture escape sized to draw something", function()
		local context = harness.Load("MiniResourceDisplay")
		harness.Login(context)

		local label = MenuLabels(FindTextureDropdown())["Blizzard"]
		local height, width = label:match("|T.-:(%d+):(%d+)|t")

		fw.not_nil(height, "the row opens with a texture escape")
		fw.truthy(tonumber(width) > 0, "the swatch has a visible width")
		fw.truthy(tonumber(height) > 0, "the swatch has a visible height")
	end)

	fw.it("draws the built-in bar for the Blizzard row", function()
		local context = harness.Load("MiniResourceDisplay")
		harness.Login(context)

		local label = MenuLabels(FindTextureDropdown())["Blizzard"]

		fw.truthy(
			label:find(context.Addon.BlizzardStatusBarTexture, 1, true),
			"the Blizzard row draws the built-in statusbar texture"
		)
	end)
end)

---Every button the Bar Order panel made with the given text, in row order.
---@return table[]
local function BarOrderButtons(spies, text)
	local header = FindHeader(spies.PanelHeader, "Bar Order")
	local buttons = {}

	for _, options in ipairs(spies.Button) do
		if options.Parent == header.Parent and options.Text == text then
			buttons[#buttons + 1] = options
		end
	end

	return buttons
end

---One Bar Order row: its Up and Down buttons and the text of its label.
---@return table? up, table? down, string? label
local function BarOrderRow(spies, index)
	local panel = FindHeader(spies.PanelHeader, "Bar Order").Parent
	local up, down = {}, {}

	for _, entry in ipairs(spies.Order) do
		if entry.Kind == "Button" and entry.Options.Parent == panel then
			if entry.Options.Text == "Up" then
				up[#up + 1] = entry.Result
			else
				down[#down + 1] = entry.Result
			end
		end
	end

	for _, region in ipairs({ panel:GetRegions() }) do
		local _, relativeTo = region:GetPoint(1)

		if region:GetObjectType() == "FontString" and relativeTo == down[index] then
			return up[index], down[index], region:GetText()
		end
	end
end

fw.describe("Bar order", function()
	fw.it("defaults to the order the bars have always stacked in", function()
		_G.MiniResourceDisplayDB = nil

		BuildContext()

		local order = _G.MiniResourceDisplayDB.BarOrder

		fw.eq(#order, 4, "every bar listed")
		fw.eq(order[1], "Health", "first")
		fw.eq(order[2], "Power", "second")
		fw.eq(order[3], "Stagger", "third")
		fw.eq(order[4], "ClassPower", "fourth")
	end)

	fw.it("drops unknown and repeated keys and appends missing ones in default order", function()
		_G.MiniResourceDisplayDB = { BarOrder = { "Removed", "ClassPower", "Health", "ClassPower" } }

		BuildContext()

		local order = _G.MiniResourceDisplayDB.BarOrder

		fw.eq(#order, 4, "every known bar once")
		fw.eq(order[1], "ClassPower", "saved first")
		fw.eq(order[2], "Health", "saved second")
		fw.eq(order[3], "Power", "missing bar appended first")
		fw.eq(order[4], "Stagger", "missing bar appended second")
	end)

	fw.it("keeps a short saved order free of repeats", function()
		_G.MiniResourceDisplayDB = { BarOrder = { "Stagger" } }

		BuildContext()

		local order = _G.MiniResourceDisplayDB.BarOrder

		fw.eq(#order, 4, "every bar listed")
		fw.eq(order[1], "Stagger", "saved first")
		fw.eq(order[2], "Health", "missing bar appended first")
		fw.eq(order[3], "Power", "missing bar appended second")
		fw.eq(order[4], "ClassPower", "missing bar appended third")
	end)

	fw.it("lists only the bars this character can show", function()
		_G.MiniResourceDisplayDB = nil

		local _, spies = BuildContext({ class = "WARRIOR" })

		fw.eq(#BarOrderButtons(spies, "Up"), 2, "health and power rows only")
		fw.eq(#BarOrderButtons(spies, "Down"), 2, "one down button per row")
	end)

	fw.it("moves a bar up and lays the display out again straight away", function()
		_G.MiniResourceDisplayDB = nil

		local _, spies = BuildContext({ class = "WARRIOR" })
		local db = _G.MiniResourceDisplayDB

		BarOrderButtons(spies, "Up")[2].OnClick()

		fw.eq(db.BarOrder[1], "Power", "power moved to the top")
		fw.eq(db.BarOrder[2], "Health", "health moved down")

		local _, relativeTo = FindHealthBar():GetPoint(1)

		fw.truthy(relativeTo ~= _G["MiniResourceDisplayFrame"], "health no longer sits on the top edge")
		fw.eq(relativeTo:GetObjectType(), "StatusBar", "health hangs under the power bar")

		BarOrderButtons(spies, "Down")[1].OnClick()

		fw.eq(db.BarOrder[1], "Health", "moved back down")
		fw.eq(db.BarOrder[2], "Power", "power back second")
	end)

	fw.it("steps over bars this character never shows", function()
		_G.MiniResourceDisplayDB = { BarOrder = { "Health", "Stagger", "ClassPower", "Power" } }

		local _, spies = BuildContext({ class = "WARRIOR" })
		local db = _G.MiniResourceDisplayDB

		BarOrderButtons(spies, "Up")[2].OnClick()

		fw.eq(db.BarOrder[1], "Power", "power took health's place in one press")
		fw.eq(db.BarOrder[2], "Stagger", "hidden bar kept its place")
		fw.eq(db.BarOrder[3], "ClassPower", "hidden bar kept its place")
		fw.eq(db.BarOrder[4], "Health", "health took power's place")
	end)

	fw.it("undoes a move down with a move up", function()
		_G.MiniResourceDisplayDB = { BarOrder = { "Health", "Stagger", "ClassPower", "Power" } }

		local _, spies = BuildContext({ class = "WARRIOR" })
		local db = _G.MiniResourceDisplayDB

		BarOrderButtons(spies, "Down")[1].OnClick()
		BarOrderButtons(spies, "Up")[2].OnClick()

		fw.eq(db.BarOrder[1], "Health", "first restored")
		fw.eq(db.BarOrder[2], "Stagger", "second restored")
		fw.eq(db.BarOrder[3], "ClassPower", "third restored")
		fw.eq(db.BarOrder[4], "Power", "fourth restored")
	end)

	fw.it("relabels the rows after a move", function()
		_G.MiniResourceDisplayDB = nil

		local _, spies = BuildContext({ class = "WARRIOR" })

		BarOrderButtons(spies, "Up")[2].OnClick()

		local firstUp, firstDown, firstLabel = BarOrderRow(spies, 1)
		local lastUp, lastDown, lastLabel = BarOrderRow(spies, 2)

		fw.eq(firstLabel, "Power", "first row label")
		fw.eq(lastLabel, "Health", "second row label")
		fw.falsy(firstUp:IsEnabled(), "top row cannot move up")
		fw.truthy(firstDown:IsEnabled(), "top row can move down")
		fw.truthy(lastUp:IsEnabled(), "bottom row can move up")
		fw.falsy(lastDown:IsEnabled(), "bottom row cannot move down")
	end)

	fw.it("relabels the rows after a reset", function()
		_G.MiniResourceDisplayDB = { BarOrder = { "Power", "Health" } }

		local _, spies = BuildContext({ class = "WARRIOR" })

		fw.eq(select(3, BarOrderRow(spies, 1)), "Power", "saved order shown first")

		FindHeader(spies.PanelHeader, nil).Reset.OnAccept()

		local firstUp, _, firstLabel = BarOrderRow(spies, 1)
		local _, lastDown, lastLabel = BarOrderRow(spies, 2)

		fw.eq(firstLabel, "Health", "first row label")
		fw.eq(lastLabel, "Power", "second row label")
		fw.falsy(firstUp:IsEnabled(), "top row cannot move up")
		fw.falsy(lastDown:IsEnabled(), "bottom row cannot move down")
	end)

	fw.it("goes back to the default order on reset", function()
		_G.MiniResourceDisplayDB = { BarOrder = { "Power", "Health" } }

		local _, spies = BuildContext({ class = "WARRIOR" })

		FindHeader(spies.PanelHeader, nil).Reset.OnAccept()

		local order = _G.MiniResourceDisplayDB.BarOrder

		fw.eq(order[1], "Health", "health first again")
		fw.eq(order[2], "Power", "power second again")
	end)
end)

fw.describe("Config panel: Power Cost tab", function()
	local function Build(costApi)
		_G.MiniResourceDisplayDB = nil

		local context = harness.Load("MiniResourceDisplay")
		local framework = context.Addon.Framework
		local order = {}
		local spies = {
			PanelHeader = Spy(framework, "PanelHeader", order),
			Checkbox = Spy(framework, "Checkbox", order),
			ColorSwatch = Spy(framework, "ColorSwatch", order),
		}

		_G.C_Spell.GetSpellPowerCost = costApi
		_G.GetSpellPowerCost = nil

		harness.Login(context)

		return context, spies
	end

	local function FindCheckbox(spies)
		for _, options in ipairs(spies.Checkbox) do
			if options.LabelText == "Show power cost prediction" then
				return options
			end
		end
	end

	fw.it("exists when the client can tell a spell's cost", function()
		local _, spies = Build(function() end)

		fw.not_nil(FindHeader(spies.PanelHeader, "Power Cost"), "header")
		fw.not_nil(FindCheckbox(spies), "checkbox")
	end)

	fw.it("is absent when neither cost API exists", function()
		local _, spies = Build(nil)

		fw.is_nil(FindHeader(spies.PanelHeader, "Power Cost"), "header")
		fw.is_nil(FindCheckbox(spies), "checkbox")
	end)

	fw.it("toggles the saved setting", function()
		local _, spies = Build(function() end)
		local options = FindCheckbox(spies)

		fw.eq(options.GetValue(), true, "on by default")

		options.SetValue(false)

		fw.eq(_G.MiniResourceDisplayDB.PowerCost.Enabled, false, "saved")
	end)

	fw.it("saves the swatch colour and opacity", function()
		local _, spies = Build(function() end)
		local swatch

		for _, options in ipairs(spies.ColorSwatch) do
			if options.Parent.name == "Power Cost" then
				swatch = options
			end
		end

		fw.not_nil(swatch, "swatch")

		swatch.SetValue(0.1, 0.2, 0.3, 0.5)

		local cost = _G.MiniResourceDisplayDB.PowerCost

		fw.eq(cost.Color[2], 0.2, "green")
		fw.eq(cost.Opacity, 0.5, "opacity")
	end)
end)

fw.describe("Config panel: Hide when mounted", function()
	fw.it("saves the setting from the Misc tab and applies it at once", function()
		_G.MiniResourceDisplayDB = { AlwaysShow = true }

		local _, spies = BuildContext()
		local options

		for _, checkbox in ipairs(spies.Checkbox) do
			if checkbox.LabelText == "Hide when mounted" then
				options = checkbox
			end
		end

		fw.not_nil(options, "checkbox")
		fw.eq(options.Parent.name, "Misc", "tab")
		fw.eq(options.GetValue(), false, "off by default")

		local container = _G["MiniResourceDisplayFrame"]
		local realIsMounted = _G.IsMounted
		_G.IsMounted = function()
			return true
		end

		fw.truthy(container.IsShowing, "showing before the toggle")

		options.SetValue(true)
		_G.IsMounted = realIsMounted

		fw.eq(_G.MiniResourceDisplayDB.HideWhenMounted, true, "saved")
		fw.falsy(container.IsShowing, "hidden at once")
	end)
end)

fw.describe("Config panel: Shapeshift Mana tab", function()
	local function Find(calls, label)
		for _, options in ipairs(calls) do
			if options.LabelText == label then
				return options
			end
		end
	end

	local function BuildDruid()
		_G.MiniResourceDisplayDB = nil

		return BuildContext({ class = "DRUID" })
	end

	fw.it("exists for a druid, after the Class Power tab", function()
		local _, spies = BuildDruid()
		local header = FindHeader(spies.PanelHeader, "Shapeshift Mana")
		local manaIndex, classPowerIndex

		for i, entry in ipairs(spies.Order) do
			if entry.Kind == "PanelHeader" and entry.Options.Title == "Shapeshift Mana" then
				manaIndex = i
			elseif entry.Kind == "PanelHeader" and entry.Options.Title == "Class Power" then
				classPowerIndex = i
			end
		end

		fw.not_nil(header, "header")
		fw.not_nil(Find(spies.Checkbox, "Show mana when shapeshifted"), "checkbox")
		fw.truthy(manaIndex > classPowerIndex, "after Class Power")
	end)

	fw.it("is absent for another class", function()
		_G.MiniResourceDisplayDB = nil

		local _, spies = BuildContext({ class = "WARRIOR" })

		fw.is_nil(FindHeader(spies.PanelHeader, "Shapeshift Mana"), "header")
		fw.is_nil(Find(spies.Checkbox, "Show mana when shapeshifted"), "checkbox")
	end)

	fw.it("toggles the saved setting, off by default", function()
		local _, spies = BuildDruid()
		local options = Find(spies.Checkbox, "Show mana when shapeshifted")

		fw.eq(options.GetValue(), false, "off by default")

		options.SetValue(true)

		fw.eq(_G.MiniResourceDisplayDB.ShapeshiftMana.Enabled, true, "saved")
	end)

	fw.it("offers the four positions and refuses any other", function()
		local _, spies = BuildDruid()
		local options = Find(spies.Dropdown, "Position")
		local items = options.Items

		fw.eq(#items, 4, "count")
		fw.eq(items[1], "Below", "first")
		fw.eq(items[2], "Above", "second")
		fw.eq(items[3], "Inside", "third")
		fw.eq(items[4], "Manual", "fourth")

		options.SetValue("Inside")
		fw.eq(_G.MiniResourceDisplayDB.ShapeshiftMana.Position, "Inside", "saved")

		options.SetValue("Sideways")
		fw.eq(_G.MiniResourceDisplayDB.ShapeshiftMana.Position, "Below", "unknown falls back to the default")
	end)

	fw.it("offers None and the main bars' text modes, and refuses any other", function()
		local _, spies = BuildDruid()
		local options = Find(spies.Dropdown, "Mana Bar Text")

		fw.eq(options.Items[1], "None", "first")
		fw.eq(options.Items[2], "Value", "second")
		fw.eq(options.Items[3], "Percent", "third")

		options.SetValue("Percent")
		fw.eq(_G.MiniResourceDisplayDB.ShapeshiftMana.Text, "Percent", "saved")

		options.SetValue("Bogus")
		fw.eq(_G.MiniResourceDisplayDB.ShapeshiftMana.Text, "None", "unknown falls back to the default")
	end)

	for _, case in ipairs({
		{ Label = "Height", Key = "Height", Low = 2, High = 30 },
		{ Label = "Gap", Key = "Gap", Low = 0, High = 20 },
		{ Label = "Mana Text Size", Key = "FontSize", Low = 8, High = 24 },
		{ Label = "Manual Vertical Offset", Key = "OffsetY", Low = -200, High = 200 },
	}) do
		fw.it("clamps " .. case.Label .. " to " .. case.Low .. " to " .. case.High, function()
			local _, spies = BuildDruid()
			local options

			for _, slider in ipairs(spies.Slider) do
				if slider.LabelText == case.Label and slider.Parent.name == "Shapeshift Mana" then
					options = slider
				end
			end

			fw.not_nil(options, "slider")

			options.SetValue(case.High + 50)
			fw.eq(_G.MiniResourceDisplayDB.ShapeshiftMana[case.Key], case.High, "high")

			options.SetValue(case.Low - 50)
			fw.eq(_G.MiniResourceDisplayDB.ShapeshiftMana[case.Key], case.Low, "low")
		end)
	end
end)
