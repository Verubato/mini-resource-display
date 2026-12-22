-- Covers GetPowerColor's priority cascade, GetConfiguredTexture's LSM lookup, the FadeTo state
-- machine, the incoming heal option, the saved position, and the stagger bar, none of which
-- other suites reach.
--
-- These are file-local to MiniResourceDisplay.lua, so every test drives them through the
-- events and public API a real client would use rather than reaching in directly.

local fw = require("TestFramework")
local harness = require("AddonHarness")
local WowMock = require("WowMock")

---The player's container frame, the same one Config's texture test finds bars under.
---@return table?
local function FindContainer()
	return _G["MiniResourceDisplayFrame"]
end

---StatusBars are created against the container in a fixed order: health, incoming heal,
---regular absorb, absorb backing, overshield, stagger, then power last.
---@return table?
local function FindPowerBar()
	local container = FindContainer()
	local found

	for _, frame in ipairs(WowMock.Frames) do
		if frame:GetObjectType() == "StatusBar" and frame:GetParent() == container then
			found = frame
		end
	end

	return found
end

---@return table?
local function FindHealthBar()
	local container = FindContainer()

	for _, frame in ipairs(WowMock.Frames) do
		if frame:GetObjectType() == "StatusBar" and frame:GetParent() == container then
			return frame
		end
	end
end

fw.describe("GetPowerColor priority cascade", function()
	fw.it("uses the power type's colour when type colouring is on", function()
		local context = harness.Load("MiniResourceDisplay")
		harness.Login(context)

		-- Type colouring is on by default, so login already ran the bar through this branch.
		local r, g, b = FindPowerBar():GetStatusBarColor()

		-- WowMock's PowerBarColor answers every power type with the same generic shade, so
		-- this pins that shade rather than a real class colour.
		fw.eq(r, 0.5, "type colour red")
		fw.eq(g, 0.5, "type colour green")
		fw.eq(b, 0.5, "type colour blue")
	end)

	fw.it("uses the configured colour when type colouring is off", function()
		local context = harness.Load("MiniResourceDisplay")
		harness.Login(context)

		_G.MiniResourceDisplayDB.PowerUseTypeColor = false
		_G.MiniResourceDisplayDB.PowerColor = { 0.1, 0.2, 0.3 }
		context.Addon:Reload()

		local r, g, b = FindPowerBar():GetStatusBarColor()

		fw.eq(r, 0.1, "configured red")
		fw.eq(g, 0.2, "configured green")
		fw.eq(b, 0.3, "configured blue")
	end)

	fw.it("falls back to the built-in default when nothing is configured", function()
		local context = harness.Load("MiniResourceDisplay")
		harness.Login(context)

		_G.MiniResourceDisplayDB.PowerUseTypeColor = false
		_G.MiniResourceDisplayDB.PowerColor = nil
		context.Addon:Reload()

		local r, g, b = FindPowerBar():GetStatusBarColor()

		-- Pinned so a change to the shipped default is caught here rather than only in the
		-- config panel's own colour picker.
		fw.eq(r, 0.2, "default red")
		fw.eq(g, 0.6, "default green")
		fw.eq(b, 1.0, "default blue")
	end)
end)

fw.describe("GetConfiguredTexture", function()
	fw.it("resolves a registered LibSharedMedia name to its path", function()
		local context = harness.Load("MiniResourceDisplay")
		harness.Login(context)

		local lsm = LibStub and LibStub("LibSharedMedia-3.0", true)
		fw.not_nil(lsm, "LibSharedMedia resolves under the mock")

		local name = "MiniResourceDisplay BarGroup Texture"
		local path = "Interface\\AddOns\\Test\\BarGroupTexture.tga"
		lsm:Register("statusbar", name, path)

		_G.MiniResourceDisplayDB.Texture = name
		context.Addon:Reload()

		local texture = FindHealthBar():GetStatusBarTexture()

		fw.eq(texture and texture:GetTexture(), path, "health bar drew the registered file")
	end)

	fw.it("falls back to the addon's own default when LibSharedMedia itself answers nothing", function()
		local context = harness.Load("MiniResourceDisplay")
		harness.Login(context)

		local lsm = LibStub and LibStub("LibSharedMedia-3.0", true)
		local realFetch = lsm.Fetch
		lsm.Fetch = function()
			return nil
		end

		_G.MiniResourceDisplayDB.Texture = "MiniResourceDisplay Never Registered"

		local ok, err = pcall(function()
			context.Addon:Reload()

			local texture = FindHealthBar():GetStatusBarTexture()

			-- Pinned so a change to the shipped fallback is caught here too.
			fw.eq(texture and texture:GetTexture(), "Interface\\TARGETINGFRAME\\UI-StatusBar", "drew the addon's own fallback")
		end)

		lsm.Fetch = realFetch

		if not ok then
			error(err, 0)
		end
	end)
end)

fw.describe("FadeTo state machine", function()
	local context

	fw.before_each(function()
		context = harness.Load("MiniResourceDisplay")
		harness.Login(context)
	end)

	fw.it("fades in to full alpha on entering combat", function()
		WowMock.State.InCombat = true
		WowMock.FireEvent("PLAYER_REGEN_DISABLED")

		local container = FindContainer()

		fw.truthy(container.IsShowing, "showing")
		fw.eq(container.TargetAlpha, 1, "target alpha")
		fw.truthy(container.FadeIn:IsPlaying(), "fade in playing")
		fw.falsy(container.FadeOut:IsPlaying(), "fade out not playing")
	end)

	fw.it("fades out to zero on leaving combat", function()
		WowMock.State.InCombat = true
		WowMock.FireEvent("PLAYER_REGEN_DISABLED")

		WowMock.State.InCombat = false
		WowMock.FireEvent("PLAYER_REGEN_ENABLED")

		local container = FindContainer()

		fw.falsy(container.IsShowing, "not showing")
		fw.eq(container.TargetAlpha, 0, "target alpha")
		fw.truthy(container.FadeOut:IsPlaying(), "fade out playing")
		fw.falsy(container.FadeIn:IsPlaying(), "fade in stopped")
	end)

	fw.it("reversing direction mid-fade stops the running animation instead of stacking one", function()
		WowMock.State.InCombat = true
		WowMock.FireEvent("PLAYER_REGEN_DISABLED")

		WowMock.State.InCombat = false
		WowMock.FireEvent("PLAYER_REGEN_ENABLED")

		local container = FindContainer()
		fw.truthy(container.FadeOut:IsPlaying(), "fade out started")

		-- Back into combat before the fade out finished.
		WowMock.State.InCombat = true
		WowMock.FireEvent("PLAYER_REGEN_DISABLED")

		fw.falsy(container.FadeOut:IsPlaying(), "fade out was stopped rather than left running")
		fw.truthy(container.FadeIn:IsPlaying(), "fade in took over")
	end)

	fw.it("does not restart the animation for a repeated call with nothing changed", function()
		WowMock.State.InCombat = true
		WowMock.FireEvent("PLAYER_REGEN_DISABLED")

		local container = FindContainer()

		-- Simulate the animation having already finished, the way OnFinished would leave it.
		container.FadeIn:Stop()

		-- Still in combat: nothing about the requested state changed, so this should be a
		-- no-op rather than replaying the animation.
		WowMock.FireEvent("PLAYER_REGEN_DISABLED")

		fw.falsy(container.FadeIn:IsPlaying(), "fade in was not replayed")
	end)
end)

---The incoming heal bar is the second StatusBar parented to the container, after health.
---@return table?
local function FindIncomingHealBar()
	local container = FindContainer()
	local seen = 0

	for _, frame in ipairs(WowMock.Frames) do
		if frame:GetObjectType() == "StatusBar" and frame:GetParent() == container then
			seen = seen + 1
			if seen == 2 then
				return frame
			end
		end
	end
end

fw.describe("Incoming heal prediction option", function()
	local realIncoming = _G.UnitGetIncomingHeals
	local realHealth = _G.UnitHealth

	fw.it("defaults to on and shows the bar", function()
		local context = harness.Load("MiniResourceDisplay")
		harness.Login(context)

		fw.eq(_G.MiniResourceDisplayDB.ShowIncomingHeal, true, "default")
		fw.truthy(FindIncomingHealBar():IsShown(), "bar shown")
	end)

	fw.it("hides the bar and skips the heal data when off", function()
		local context = harness.Load("MiniResourceDisplay")
		harness.Login(context)

		-- Missing health has to cover the heal, or the calculator caps it to 0 either way.
		_G.UnitHealth = function()
			return 50
		end
		_G.UnitGetIncomingHeals = function()
			return 50
		end
		_G.MiniResourceDisplayDB.ShowIncomingHeal = false
		context.Addon:Reload()

		local bar = FindIncomingHealBar()
		_G.UnitGetIncomingHeals = realIncoming
		_G.UnitHealth = realHealth

		fw.falsy(bar:IsShown(), "bar hidden")
		fw.eq(bar:GetValue(), 0, "no heal value pushed to the bar")
	end)

	fw.it("shows the bar again without a reload when turned back on", function()
		local context = harness.Load("MiniResourceDisplay")
		harness.Login(context)

		_G.MiniResourceDisplayDB.ShowIncomingHeal = false
		context.Addon:Reload()
		_G.MiniResourceDisplayDB.ShowIncomingHeal = true
		context.Addon:Reload()

		fw.truthy(FindIncomingHealBar():IsShown(), "bar shown again")
	end)
end)

-- How far below each anchor point the top edge sits, as a share of the frame's height.
local POINT_TOP_OFFSET = {
	TOPLEFT = 0, TOP = 0, TOPRIGHT = 0,
	LEFT = 0.5, CENTER = 0.5, RIGHT = 0.5,
	BOTTOMLEFT = 1, BOTTOM = 1, BOTTOMRIGHT = 1,
}

---The mock lays nothing out, so the top edge is read as an offset from the container's anchor.
---@param container table
---@return number
local function TopEdge(container)
	local point, _, _, _, y = container:GetPoint(1)
	return y + container:GetHeight() * POINT_TOP_OFFSET[point]
end

---Points both spec APIs at one spec, the way TestClassPower.lua does.
local function SetSpec(specId)
	_G.C_SpecializationInfo.GetSpecialization = function()
		return 1
	end
	_G.C_SpecializationInfo.GetSpecializationInfo = function()
		return specId
	end
end

-- Health and power rows plus the container's padding, with the default Gap of 0.
local DEFAULT_HEIGHT = 15 + 15 + 2 * 2
local DEFAULT_PET_HEIGHT = 15 + 2 * 2

fw.describe("Position", function()
	fw.it("puts the default top edge where the old centred display had it", function()
		_G.MiniResourceDisplayDB = nil

		local context = harness.Load("MiniResourceDisplay", { class = "WARRIOR" })
		harness.Login(context)

		local db = _G.MiniResourceDisplayDB
		local container = FindContainer()

		fw.eq(container:GetHeight(), DEFAULT_HEIGHT, "default height")
		fw.eq(db.Point, "TOP", "anchored by its top edge")
		fw.eq(db.RelativePoint, "CENTER", "still measured from the screen centre")
		fw.eq(TopEdge(container), -140 + DEFAULT_HEIGHT / 2, "top edge of a display centred 140 px down")

		db.ShowPetBar = true
		context.Addon:Reload()

		local pet = _G["MiniResourceDisplayPetFrame"]

		fw.eq(db.Pet.Point, "TOP", "pet anchored by its top edge")
		fw.eq(pet:GetHeight(), DEFAULT_PET_HEIGHT, "default pet height")
		fw.eq(TopEdge(pet), -165 + DEFAULT_PET_HEIGHT / 2, "top edge of a pet bar centred 165 px down")
	end)

	fw.it("keeps the default top edge for a fresh install that logs in with a class power row", function()
		_G.MiniResourceDisplayDB = nil

		local context = harness.Load("MiniResourceDisplay", { class = "ROGUE" })
		_G.UnitPower = function() return 3 end
		_G.UnitPowerMax = function() return 5 end
		harness.Login(context)

		local container = FindContainer()

		fw.eq(container:GetHeight(), DEFAULT_HEIGHT + _G.MiniResourceDisplayDB.ClassPower.Height, "row shown")
		fw.eq(TopEdge(container), -140 + DEFAULT_HEIGHT / 2, "the row hangs below the default top edge")
	end)

	fw.it("keeps the top edge in place when cat form adds the class power row", function()
		_G.MiniResourceDisplayDB = nil

		local context = harness.Load("MiniResourceDisplay", { class = "DRUID" })
		_G.UnitPower = function() return 3 end
		_G.UnitPowerMax = function() return 5 end
		_G.UnitPowerType = function() return 0, "MANA" end
		harness.Login(context)

		local container = FindContainer()
		local top = TopEdge(container)
		local height = container:GetHeight()

		_G.UnitPowerType = function() return 3, "ENERGY" end
		WowMock.FireEvent("UNIT_DISPLAYPOWER", "player")

		fw.eq(container:GetHeight(), height + _G.MiniResourceDisplayDB.ClassPower.Height, "grew by the row")
		fw.eq(TopEdge(container), top, "top edge did not move")

		_G.UnitPowerType = function() return 0, "MANA" end
		WowMock.FireEvent("UNIT_DISPLAYPOWER", "player")

		fw.eq(container:GetHeight(), height, "shrank back")
		fw.eq(TopEdge(container), top, "top edge still did not move")
	end)

	fw.it("moves an old centred position onto the top edge once, without moving it", function()
		_G.MiniResourceDisplayDB = {
			Point = "CENTER",
			RelativeTo = "UIParent",
			RelativePoint = "CENTER",
			X = 12,
			Y = -200,
			ShowPetBar = true,
			Pet = { Point = "CENTER", RelativeTo = "UIParent", RelativePoint = "CENTER", X = 5, Y = -250 },
		}

		local context = harness.Load("MiniResourceDisplay", { class = "WARRIOR" })
		harness.Login(context)

		local db = _G.MiniResourceDisplayDB

		fw.eq(db.Point, "TOP", "saved point")
		fw.eq(db.RelativePoint, "CENTER", "relative point kept")
		fw.eq(db.X, 12, "x kept")
		fw.eq(db.Y, -200 + DEFAULT_HEIGHT / 2, "y moved up by half the height")
		fw.eq(TopEdge(FindContainer()), -200 + DEFAULT_HEIGHT / 2, "top edge where the centred one had it")

		fw.eq(db.Pet.Point, "TOP", "pet saved point")
		fw.eq(db.Pet.X, 5, "pet x kept")
		fw.eq(db.Pet.Y, -250 + DEFAULT_PET_HEIGHT / 2, "pet y moved up by half its height")

		-- A new height would move the top edge if a converted position were converted again.
		db.Height = 20
		context.Addon:Reload()

		fw.eq(db.Point, "TOP", "a second pass keeps the top point")
		fw.eq(db.Y, -200 + DEFAULT_HEIGHT / 2, "a second pass keeps y")
		fw.eq(TopEdge(FindContainer()), -200 + DEFAULT_HEIGHT / 2, "a second pass keeps the top edge")
	end)

	fw.it("uses the height at the time it converts, class power row included", function()
		_G.MiniResourceDisplayDB = { Point = "CENTER", RelativeTo = "UIParent", RelativePoint = "CENTER", X = 0, Y = -140 }

		local context = harness.Load("MiniResourceDisplay", { class = "ROGUE" })
		_G.UnitPower = function() return 3 end
		_G.UnitPowerMax = function() return 5 end
		harness.Login(context)

		local db = _G.MiniResourceDisplayDB
		local height = DEFAULT_HEIGHT + db.ClassPower.Height

		fw.eq(FindContainer():GetHeight(), height, "class power row counted")
		fw.eq(db.Y, -140 + height / 2, "top edge of the taller display")
	end)

	fw.it("keeps a bottom anchored position's left edge and lifts it by the full height", function()
		_G.MiniResourceDisplayDB = {
			Point = "BOTTOMLEFT",
			RelativeTo = "UIParent",
			RelativePoint = "BOTTOMLEFT",
			X = 300,
			Y = 200,
		}

		local context = harness.Load("MiniResourceDisplay", { class = "WARRIOR" })
		harness.Login(context)

		local db = _G.MiniResourceDisplayDB

		fw.eq(db.Point, "TOPLEFT", "saved point")
		fw.eq(db.RelativePoint, "BOTTOMLEFT", "relative point kept")
		fw.eq(db.X, 300, "x kept")
		fw.eq(db.Y, 200 + DEFAULT_HEIGHT, "y moved up by the height")
	end)

	fw.it("puts a dropped frame back on its top edge, and lock and reset still apply", function()
		_G.MiniResourceDisplayDB = nil

		local context = harness.Load("MiniResourceDisplay", { class = "WARRIOR" })
		harness.Login(context)

		local db = _G.MiniResourceDisplayDB
		local container = FindContainer()

		-- The client re-anchors a dragged frame by a point of its own choosing.
		container:ClearAllPoints()
		container:SetPoint("CENTER", _G.UIParent, "CENTER", 40, -60)
		container:GetScript("OnDragStop")(container)

		fw.eq(db.Point, "TOP", "saved point")
		fw.eq(db.X, 40, "saved x")
		fw.eq(db.Y, -60 + DEFAULT_HEIGHT / 2, "saved y")
		fw.eq((container:GetPoint(1)), "TOP", "frame re-anchored")
		fw.eq(TopEdge(container), -60 + DEFAULT_HEIGHT / 2, "frame did not move")

		db.Locked = true
		context.Addon:Reload()
		fw.falsy(container:IsMovable(), "locked")

		_G.SlashCmdList.MINIRESOURCEDISPLAY("reset")

		fw.eq(db.Point, "TOP", "reset point")
		fw.eq(db.Y, -123, "reset y")
		fw.falsy(db.Locked, "reset unlocks")
		fw.truthy(container:IsMovable(), "movable again")
		fw.eq(TopEdge(container), -123, "frame back at the default")
	end)
end)

---Font strings are made for health, power, then stagger, so the stagger bar is the third bar
---one of them is centred on.
---@param container table? defaults to the player's container
---@return table? bar, table? text
local function FindStaggerBar(container)
	container = container or FindContainer()
	local seen = 0

	for _, frame in ipairs(WowMock.Frames) do
		if frame:GetParent() == container then
			for _, region in ipairs({ frame:GetRegions() }) do
				if region:GetObjectType() == "FontString" then
					local _, relativeTo = region:GetPoint(1)

					if type(relativeTo) == "table" and relativeTo:GetObjectType() == "StatusBar" then
						seen = seen + 1

						if seen == 3 then
							return relativeTo, region
						end
					end
				end
			end
		end
	end
end

local BREWMASTER = 268
local WINDWALKER = 269

---Current health sits below max so a bar ranged on max health reads differently from one
---ranged on current health.
---@param beforeLogin fun()? runs after the load installs a fresh mock, for globals it would reset
local function LoginWithStagger(classToken, specId, stagger, beforeLogin)
	local context = harness.Load("MiniResourceDisplay", { class = classToken })
	SetSpec(specId)

	if beforeLogin then
		beforeLogin()
	end

	_G.UnitStagger = function()
		return stagger
	end
	_G.UnitHealth = function()
		return 80
	end
	_G.UnitHealthMax = function()
		return 200
	end

	harness.Login(context)

	-- Saved variables carry over between tests, so an earlier test may have changed these.
	local db = _G.MiniResourceDisplayDB
	db.ShowStagger = true
	db.ShowText = true
	db.UsePercent = false
	db.HideTextSuffix = false
	db.ShowHealth = true
	db.ShowPower = true
	-- A Windwalker's chi row would otherwise come and go alongside the stagger row.
	db.ClassPower.Enabled = false
	context.Addon:Reload()

	return context
end

---@return number, number, number
local function StaggerColor()
	local r, g, b = FindStaggerBar():GetStatusBarColor()
	return r, g, b
end

fw.describe("Stagger bar", function()
	fw.it("defaults to on for a fresh install", function()
		_G.MiniResourceDisplayDB = nil

		local context = harness.Load("MiniResourceDisplay", { class = "MONK" })
		SetSpec(BREWMASTER)
		harness.Login(context)

		fw.eq(_G.MiniResourceDisplayDB.ShowStagger, true, "default")
		fw.truthy(FindStaggerBar():IsShown(), "bar shown")
	end)

	fw.it("shows the staggered amount against max health for a Brewmaster", function()
		LoginWithStagger("MONK", BREWMASTER, 40)

		local bar = FindStaggerBar()
		local min, max = bar:GetMinMaxValues()

		fw.truthy(bar:IsShown(), "bar shown")
		fw.eq(bar:GetValue(), 40, "stagger value")
		fw.eq(min, 0, "starts at zero")
		fw.eq(max, 200, "ranged on max health")
	end)

	fw.it("sits under the power bar as its own row", function()
		LoginWithStagger("MONK", BREWMASTER, 40)

		local db = _G.MiniResourceDisplayDB
		local bar = FindStaggerBar()
		local point, relativeTo, relativePoint, x, y = bar:GetPoint(1)

		fw.eq(point, "TOPLEFT", "point")
		fw.truthy(relativeTo == FindPowerBar(), "anchored to the power bar")
		fw.eq(relativePoint, "BOTTOMLEFT", "below it")
		fw.eq(x, 0, "x")
		fw.eq(y, -db.Gap, "one gap down")
		fw.eq(bar:GetHeight(), db.StaggerHeight, "its own height")
		fw.eq(FindContainer():GetHeight(), DEFAULT_HEIGHT + db.Gap + db.StaggerHeight, "the container has room for it")
	end)

	fw.it("takes the configured height", function()
		local context = LoginWithStagger("MONK", BREWMASTER, 40)

		_G.MiniResourceDisplayDB.StaggerHeight = 14
		context.Addon:Reload()

		fw.eq(FindStaggerBar():GetHeight(), 14, "bar height")
		fw.eq(FindContainer():GetHeight(), DEFAULT_HEIGHT + _G.MiniResourceDisplayDB.Gap + 14, "container height")

		_G.MiniResourceDisplayDB.StaggerHeight = 10
		context.Addon:Reload()
	end)

	fw.it("puts a Mists Brewmaster's chi row under the stagger bar", function()
		local context = LoginWithStagger("MONK", BREWMASTER, 40, function()
			_G.WOW_PROJECT_ID = _G.WOW_PROJECT_MISTS_CLASSIC
			_G.Enum.PowerType.Chi = 12
		end)

		_G.MiniResourceDisplayDB.ClassPower.Enabled = true
		context.Addon:Reload()

		local bar = FindStaggerBar()
		local row

		for _, frame in ipairs(WowMock.Frames) do
			if frame:GetObjectType() == "Frame" and frame:GetParent() == FindContainer() and frame:IsShown() then
				local _, relativeTo = frame:GetPoint(1)

				if relativeTo == bar then
					row = frame
				end
			end
		end

		fw.not_nil(row, "chi row anchored to the stagger bar")
	end)

	fw.it("grows downward when the player changes into Brewmaster", function()
		LoginWithStagger("MONK", WINDWALKER, 40)

		local container = FindContainer()
		local top = TopEdge(container)
		local height = container:GetHeight()

		SetSpec(BREWMASTER)
		WowMock.FireEvent("PLAYER_SPECIALIZATION_CHANGED", "player")

		local db = _G.MiniResourceDisplayDB

		fw.truthy(FindStaggerBar():IsShown(), "bar shown")
		fw.eq(container:GetHeight(), height + db.Gap + db.StaggerHeight, "grew by the stagger row")
		fw.eq(TopEdge(container), top, "top edge did not move")
	end)

	fw.it("grows downward when only a stagger change reveals the Brewmaster spec", function()
		LoginWithStagger("MONK", WINDWALKER, 40)

		local container = FindContainer()
		local top = TopEdge(container)
		local height = container:GetHeight()

		SetSpec(BREWMASTER)
		WowMock.FireEvent("UNIT_AURA", "player")

		local db = _G.MiniResourceDisplayDB

		fw.truthy(FindStaggerBar():IsShown(), "bar shown")
		fw.eq(container:GetHeight(), height + db.Gap + db.StaggerHeight, "grew by the stagger row")
		fw.eq(TopEdge(container), top, "top edge did not move")
	end)

	fw.it("moves an old centred Brewmaster position by the height it had before the stagger row", function()
		_G.MiniResourceDisplayDB = {
			Point = "CENTER",
			RelativeTo = "UIParent",
			RelativePoint = "CENTER",
			X = 0,
			Y = -140,
		}

		LoginWithStagger("MONK", BREWMASTER, 40)

		local db = _G.MiniResourceDisplayDB

		fw.truthy(FindStaggerBar():IsShown(), "bar shown")
		fw.eq(db.Point, "TOP", "saved point")
		fw.eq(db.Y, -140 + DEFAULT_HEIGHT / 2, "top edge where the 2.9.0 display had it")
		fw.eq(TopEdge(FindContainer()), -140 + DEFAULT_HEIGHT / 2, "frame top edge")
	end)

	fw.it("puts a dropped Brewmaster frame back on its top edge, stagger row included", function()
		LoginWithStagger("MONK", BREWMASTER, 40)

		local db = _G.MiniResourceDisplayDB
		local container = FindContainer()
		local height = container:GetHeight()

		fw.eq(height, DEFAULT_HEIGHT + db.Gap + db.StaggerHeight, "stagger row counted")

		container:ClearAllPoints()
		container:SetPoint("CENTER", _G.UIParent, "CENTER", 40, -60)
		container:GetScript("OnDragStop")(container)

		fw.eq(db.Point, "TOP", "saved point")
		fw.eq(db.Y, -60 + height / 2, "saved y")
		fw.eq(TopEdge(container), -60 + height / 2, "frame did not move")
	end)

	fw.it("shrinks back upward when the option is turned off", function()
		local context = LoginWithStagger("MONK", BREWMASTER, 40)

		local container = FindContainer()
		local top = TopEdge(container)

		_G.MiniResourceDisplayDB.ShowStagger = false
		context.Addon:Reload()

		fw.eq(container:GetHeight(), DEFAULT_HEIGHT, "stagger row gone")
		fw.eq(TopEdge(container), top, "top edge did not move")
	end)

	fw.it("builds nothing for another class, even with the Brewmaster spec id", function()
		LoginWithStagger("WARRIOR", BREWMASTER, 40)

		fw.is_nil(FindStaggerBar(), "no stagger bar")
		fw.eq(FindContainer():GetHeight(), DEFAULT_HEIGHT, "no room made for one")
		fw.eq(WowMock.FireEvent("UNIT_AURA", "player"), 0, "no frame listens for UNIT_AURA")
	end)

	fw.it("listens for UNIT_AURA as a monk", function()
		LoginWithStagger("MONK", BREWMASTER, 40)

		fw.truthy(WowMock.FireEvent("UNIT_AURA", "player") > 0, "a frame listens for UNIT_AURA")
	end)

	fw.it("gives the pet bar no stagger bar", function()
		LoginWithStagger("MONK", BREWMASTER, 40)

		local petContainer = _G["MiniResourceDisplayPetFrame"]

		fw.not_nil(petContainer, "pet container exists")
		fw.is_nil(FindStaggerBar(petContainer), "no stagger bar on the pet")
	end)

	fw.it("stays hidden for a monk in another spec", function()
		LoginWithStagger("MONK", WINDWALKER, 40)

		local bar = FindStaggerBar()

		fw.falsy(bar:IsShown(), "bar hidden")
		fw.eq(bar:GetValue(), 0, "no stagger value pushed")
		fw.eq(FindContainer():GetHeight(), DEFAULT_HEIGHT, "no room made for it")
	end)

	fw.it("hides when the option is off and comes back without a reload", function()
		local context = LoginWithStagger("MONK", BREWMASTER, 40)

		_G.UnitStagger = function()
			return 15
		end
		_G.MiniResourceDisplayDB.ShowStagger = false
		context.Addon:Reload()

		local bar = FindStaggerBar()

		fw.falsy(bar:IsShown(), "bar hidden")
		fw.eq(bar:GetValue(), 40, "the new stagger was not pushed")

		_G.MiniResourceDisplayDB.ShowStagger = true
		context.Addon:Reload()

		fw.truthy(bar:IsShown(), "bar shown again")
		fw.eq(bar:GetValue(), 15, "stagger value")
	end)

	fw.it("follows a stagger change that comes with no health change", function()
		LoginWithStagger("MONK", BREWMASTER, 40)

		_G.UnitStagger = function()
			return 10
		end
		WowMock.FireEvent("UNIT_AURA", "player")

		fw.eq(FindStaggerBar():GetValue(), 10, "purified stagger")
	end)

	fw.it("takes the default colour on a fresh install", function()
		_G.MiniResourceDisplayDB = nil

		local context = harness.Load("MiniResourceDisplay", { class = "MONK" })
		SetSpec(BREWMASTER)
		harness.Login(context)

		local r, g, b = StaggerColor()

		fw.eq(r, 1, "default red")
		fw.eq(g, 0.98, "default green")
		fw.eq(b, 0.72, "default blue")
	end)

	fw.it("takes a changed colour without a reload", function()
		local context = LoginWithStagger("MONK", BREWMASTER, 40)

		_G.MiniResourceDisplayDB.StaggerColor = { 0.1, 0.2, 0.3 }
		context.Addon:Reload()

		local r, g, b = StaggerColor()

		fw.eq(r, 0.1, "configured red")
		fw.eq(g, 0.2, "configured green")
		fw.eq(b, 0.3, "configured blue")
	end)

	fw.it("shows the amount as text", function()
		LoginWithStagger("MONK", BREWMASTER, 40)

		local _, text = FindStaggerBar()

		fw.truthy(text:IsShown(), "text shown")
		fw.eq(text:GetText(), "40", "amount")
	end)

	fw.it("shows a percentage of max health, with or without the suffix", function()
		local context = LoginWithStagger("MONK", BREWMASTER, 40)

		_G.MiniResourceDisplayDB.UsePercent = true
		context.Addon:Reload()

		local _, text = FindStaggerBar()
		fw.eq(text:GetText(), "20%", "percent of max health")

		_G.MiniResourceDisplayDB.HideTextSuffix = true
		context.Addon:Reload()

		fw.eq(text:GetText(), "20", "no suffix")
	end)

	fw.it("hides the text with the other bars' text", function()
		local context = LoginWithStagger("MONK", BREWMASTER, 40)

		_G.MiniResourceDisplayDB.ShowText = false
		context.Addon:Reload()

		local _, text = FindStaggerBar()
		fw.falsy(text:IsShown(), "text hidden")
	end)

	fw.it("passes a secret stagger straight to the bar and shows the amount", function()
		local context = LoginWithStagger("MONK", BREWMASTER, 10)

		_G.MiniResourceDisplayDB.UsePercent = true
		context.Addon:Reload()

		-- Minted after the load, which installs a fresh mock and forgets earlier secrets.
		local secret = WowMock.MakeSecret(70)
		local secretMax = WowMock.MakeSecret(200)
		_G.UnitStagger = function()
			return secret
		end
		_G.UnitHealthMax = function()
			return secretMax
		end

		-- The client's AbbreviateNumbers takes a secret and hands back a secret string.
		local abbreviate = _G.AbbreviateNumbers
		_G.AbbreviateNumbers = function(value)
			if _G.issecretvalue(value) then
				return WowMock.MakeSecret("70")
			end

			return abbreviate(value)
		end

		local ok, err = pcall(WowMock.FireEvent, "UNIT_AURA", "player")
		_G.AbbreviateNumbers = abbreviate

		fw.truthy(ok, "secret stagger and max health: " .. tostring(err))

		local bar, text = FindStaggerBar()
		local _, max = bar:GetMinMaxValues()

		fw.truthy(rawequal(bar:GetValue(), secret), "secret handed to SetValue")
		fw.truthy(rawequal(max, secretMax), "secret max health handed to SetMinMaxValues")
		fw.truthy(_G.issecretvalue(text:GetText()), "the amount went to the text, not a percentage")
	end)
end)

fw.describe("Bar order", function()
	fw.it("stacks the shown bars in the saved order from the top edge", function()
		local context = LoginWithStagger("MONK", BREWMASTER, 40)
		local db = _G.MiniResourceDisplayDB
		local container = FindContainer()
		local top = TopEdge(container)
		local height = container:GetHeight()

		db.BarOrder = { "Stagger", "Power", "Health", "ClassPower" }
		context.Addon:Reload()

		local stagger = FindStaggerBar()
		local power = FindPowerBar()
		local health = FindHealthBar()

		local point, relativeTo, relativePoint, x, y = stagger:GetPoint(1)
		fw.eq(point, "TOPLEFT", "stagger point")
		fw.truthy(relativeTo == container, "stagger on the container")
		fw.eq(relativePoint, "TOPLEFT", "stagger at the top")
		fw.eq(x, db.Padding, "stagger inset by the padding")
		fw.eq(y, -db.Padding, "stagger inset by the padding")

		local _, powerAnchor, powerPoint, _, powerY = power:GetPoint(1)
		fw.truthy(powerAnchor == stagger, "power under stagger")
		fw.eq(powerPoint, "BOTTOMLEFT", "power below it")
		fw.eq(powerY, -db.Gap, "one gap down")

		_, relativeTo = health:GetPoint(1)
		fw.truthy(relativeTo == power, "health under power")

		fw.eq(container:GetHeight(), height, "same height")
		fw.eq(TopEdge(container), top, "top edge did not move")

		db.BarOrder = { "Health", "Power", "Stagger", "ClassPower" }
		context.Addon:Reload()
	end)

	fw.it("closes the gap a hidden bar leaves", function()
		local context = LoginWithStagger("MONK", BREWMASTER, 40)
		local db = _G.MiniResourceDisplayDB

		db.BarOrder = { "Stagger", "Health", "Power", "ClassPower" }
		db.ShowHealth = false
		context.Addon:Reload()

		local _, relativeTo = FindPowerBar():GetPoint(1)
		fw.truthy(relativeTo == FindStaggerBar(), "power skips the hidden health bar")

		db.ShowStagger = false
		context.Addon:Reload()

		_, relativeTo = FindPowerBar():GetPoint(1)
		fw.truthy(relativeTo == FindContainer(), "power takes the top once nothing is above it")

		db.BarOrder = { "Health", "Power", "Stagger", "ClassPower" }
		db.ShowHealth = true
		db.ShowStagger = true
		context.Addon:Reload()
	end)
end)

---The overlay is the StatusBar parented to the power bar.
---@return table?
local function FindPowerCostBar()
	local powerBar = FindPowerBar()

	for _, frame in ipairs(WowMock.Frames) do
		if frame:GetObjectType() == "StatusBar" and frame:GetParent() == powerBar then
			return frame
		end
	end
end

fw.describe("Power cost prediction", function()
	local realPowerType = _G.UnitPowerType
	local realUnitPower = _G.UnitPower
	local ENERGY = 3

	---@param costs table? what the spell cost API hands back
	---@param stage function? runs after load and before login
	local function Login(costs, stage)
		_G.MiniResourceDisplayDB = nil

		local context = harness.Load("MiniResourceDisplay")
		_G.C_Spell.GetSpellPowerCost = function()
			return costs
		end

		if stage then stage() end

		harness.Login(context)

		return context
	end

	fw.before_each(function()
		_G.UnitPowerType = realPowerType
		_G.UnitPower = realUnitPower
	end)

	fw.it("defaults to on and shades the cost of a cast", function()
		Login({ { type = 0, cost = 30 } })

		fw.eq(_G.MiniResourceDisplayDB.PowerCost.Enabled, true, "default")
		fw.falsy(FindPowerCostBar():IsShown(), "hidden before a cast")

		WowMock.FireEvent("UNIT_SPELLCAST_START", "player", "guid1", 100)

		local bar = FindPowerCostBar()
		local min, max = bar:GetMinMaxValues()

		fw.truthy(bar:IsShown(), "shown")
		fw.eq(bar:GetValue(), 30, "cost")
		fw.eq(min, 0, "starts at zero")
		fw.eq(max, 50, "ranged on current power")
	end)

	fw.it("follows power changes during a cast", function()
		Login({ { type = 0, cost = 30 } })

		WowMock.FireEvent("UNIT_SPELLCAST_START", "player", "guid1", 100)
		_G.UnitPower = function()
			return 40
		end
		WowMock.FireEvent("UNIT_POWER_FREQUENT", "player", "MANA")

		local _, max = FindPowerCostBar():GetMinMaxValues()
		fw.eq(max, 40, "ranged on the new power")
	end)

	fw.it("re-reads the cost for the new power type when the form changes mid-cast", function()
		Login({ { type = 0, cost = 10 }, { type = ENERGY, cost = 35 } })

		WowMock.FireEvent("UNIT_SPELLCAST_START", "player", "guid1", 100)
		fw.eq(FindPowerCostBar():GetValue(), 10, "mana cost first")

		_G.UnitPowerType = function()
			return ENERGY, "ENERGY"
		end
		WowMock.FireEvent("UNIT_DISPLAYPOWER", "player")

		fw.eq(FindPowerCostBar():GetValue(), 35, "energy cost after the change")
	end)

	fw.it("stays hidden when turned off", function()
		local context = Login({ { type = 0, cost = 30 } })

		_G.MiniResourceDisplayDB.PowerCost.Enabled = false
		context.Addon:Reload()
		WowMock.FireEvent("UNIT_SPELLCAST_START", "player", "guid1", 100)

		fw.falsy(FindPowerCostBar():IsShown(), "hidden")
	end)

	fw.it("hangs from the fill's right edge and fills from the right", function()
		Login({ { type = 0, cost = 30 } })

		local bar = FindPowerCostBar()
		local point, relativeTo = bar:GetPoint(1)
		local lastPoint, lastRelativeTo, lastRelativePoint = bar:GetPoint(2)

		fw.eq(point, "TOPLEFT", "first point")
		fw.truthy(relativeTo == FindPowerBar(), "first point on the power bar")
		fw.eq(lastPoint, "BOTTOMRIGHT", "second point")
		fw.truthy(lastRelativeTo == FindPowerBar():GetStatusBarTexture(), "second point on the fill")
		fw.eq(lastRelativePoint, "BOTTOMRIGHT", "fill's right edge")
		fw.eq(bar.__reverseFill, true, "reverse fill")
	end)

	for _, endEvent in ipairs({
		"UNIT_SPELLCAST_STOP",
		"UNIT_SPELLCAST_FAILED",
		"UNIT_SPELLCAST_INTERRUPTED",
		"UNIT_SPELLCAST_SUCCEEDED",
	}) do
		fw.it("hides on " .. endEvent .. " for the same cast", function()
			Login({ { type = 0, cost = 30 } })

			WowMock.FireEvent("UNIT_SPELLCAST_START", "player", "guid1", 100)
			WowMock.FireEvent(endEvent, "player", "guid1", 100)

			fw.falsy(FindPowerCostBar():IsShown(), "hidden")
		end)
	end

	fw.it("ignores an end event from another cast", function()
		Login({ { type = 0, cost = 30 } })

		WowMock.FireEvent("UNIT_SPELLCAST_START", "player", "guid2", 100)
		WowMock.FireEvent("UNIT_SPELLCAST_STOP", "player", "guid1", 100)

		fw.truthy(FindPowerCostBar():IsShown(), "still shown")
	end)

	fw.it("ignores another unit's cast", function()
		Login({ { type = 0, cost = 30 } })

		WowMock.FireEvent("UNIT_SPELLCAST_START", "target", "guid1", 100)

		fw.falsy(FindPowerCostBar():IsShown(), "hidden")
	end)

	fw.it("clears on entering the world", function()
		Login({ { type = 0, cost = 30 } })

		WowMock.FireEvent("UNIT_SPELLCAST_START", "player", "guid1", 100)
		WowMock.FireEvent("PLAYER_ENTERING_WORLD")

		fw.falsy(FindPowerCostBar():IsShown(), "hidden")
	end)

	fw.it("ignores a cost in a power the bar is not showing", function()
		Login({ { type = ENERGY, cost = 30 } })

		WowMock.FireEvent("UNIT_SPELLCAST_START", "player", "guid1", 100)

		fw.falsy(FindPowerCostBar():IsShown(), "mana bar, energy cost")
	end)

	fw.it("shades a cost in whichever power the bar is showing", function()
		Login({ { type = 0, cost = 10 }, { type = ENERGY, cost = 35 } }, function()
			_G.UnitPowerType = function()
				return ENERGY, "ENERGY"
			end
		end)

		WowMock.FireEvent("UNIT_SPELLCAST_START", "player", "guid1", 100)

		fw.truthy(FindPowerCostBar():IsShown(), "shown")
		fw.eq(FindPowerCostBar():GetValue(), 35, "the energy entry")
	end)

	fw.it("passes a secret cost and power straight to the bar", function()
		local entry = { type = 0, cost = 30 }
		Login({ entry })

		-- Minted after the load, which installs a fresh mock and forgets earlier secrets.
		local secretCost = WowMock.MakeSecret(30)
		local secretPower = WowMock.MakeSecret(50)
		entry.cost = secretCost
		_G.UnitPower = function()
			return secretPower
		end

		local ok, err = pcall(WowMock.FireEvent, "UNIT_SPELLCAST_START", "player", "guid1", 100)
		fw.truthy(ok, "secret values: " .. tostring(err))

		local bar = FindPowerCostBar()
		local _, max = bar:GetMinMaxValues()

		fw.truthy(rawequal(bar:GetValue(), secretCost), "secret cost handed to SetValue")
		fw.truthy(rawequal(max, secretPower), "secret power handed to SetMinMaxValues")
	end)

	fw.it("skips a cost entry whose type is secret", function()
		Login({ { type = WowMock.MakeSecret(0), cost = 30 } })

		local ok, err = pcall(WowMock.FireEvent, "UNIT_SPELLCAST_START", "player", "guid1", 100)

		fw.truthy(ok, "secret type: " .. tostring(err))
		fw.falsy(FindPowerCostBar():IsShown(), "hidden")
	end)

	fw.it("falls back to a global GetSpellPowerCost", function()
		_G.MiniResourceDisplayDB = nil

		local context = harness.Load("MiniResourceDisplay")
		_G.C_Spell.GetSpellPowerCost = nil
		_G.GetSpellPowerCost = function()
			return { { type = 0, cost = 12 } }
		end

		harness.Login(context)
		_G.GetSpellPowerCost = nil

		WowMock.FireEvent("UNIT_SPELLCAST_START", "player", "guid1", 100)

		fw.eq(FindPowerCostBar():GetValue(), 12, "cost from the global")
	end)

	fw.it("makes no overlay when the client cannot tell the cost", function()
		_G.MiniResourceDisplayDB = nil

		local context = harness.Load("MiniResourceDisplay")
		harness.Login(context)

		fw.is_nil(FindPowerCostBar(), "no overlay")
		fw.falsy(context.Addon:HasPowerCostPrediction(), "unsupported")
	end)

	fw.it("has its colour on the first load, before any settings change", function()
		Login({ { type = 0, cost = 30 } })

		local r, g, b, a = FindPowerCostBar():GetStatusBarColor()

		fw.eq(r, 0, "red")
		fw.eq(g, 1, "green")
		fw.eq(b, 1, "blue")
		fw.eq(a, 0.6, "opacity")
	end)

	fw.it("takes the configured colour and opacity", function()
		local context = Login({ { type = 0, cost = 30 } })

		_G.MiniResourceDisplayDB.PowerCost.Color = { 0.1, 0.2, 0.3 }
		_G.MiniResourceDisplayDB.PowerCost.Opacity = 0.4
		context.Addon:Reload()

		local r, g, b, a = FindPowerCostBar():GetStatusBarColor()

		fw.eq(r, 0.1, "red")
		fw.eq(g, 0.2, "green")
		fw.eq(b, 0.3, "blue")
		fw.eq(a, 0.4, "opacity")
	end)
end)

fw.describe("Borders", function()
	local PIXEL = "Interface\\Buttons\\WHITE8X8"

	local function Login(saved)
		_G.MiniResourceDisplayDB = saved

		local context = harness.Load("MiniResourceDisplay")
		harness.Login(context)

		return context
	end

	local function FindBorders()
		local borders = { FindHealthBar().Border, FindPowerBar().Border }

		return borders
	end

	local function Point(border, index)
		local point, _, _, x, y = border:GetPoint(index)

		return point, x, y
	end

	fw.it("draws the thin black outline by default, on the first load", function()
		Login(nil)

		for _, border in ipairs(FindBorders()) do
			local backdrop = border:GetBackdrop()

			fw.eq(backdrop.edgeFile, PIXEL, "edge file")
			fw.eq(backdrop.edgeSize, 1, "edge size")
			fw.truthy(border:IsShown(), "shown")

			local r, g, b, a = border:GetBackdropBorderColor()
			fw.eq(r + g + b, 0, "black")
			fw.eq(a, 1, "opaque")

			local topLeft, tlx, tly = Point(border, 1)
			local bottomRight, brx, bry = Point(border, 2)
			fw.eq(topLeft, "TOPLEFT", "first point")
			fw.eq(tlx, -1, "left")
			fw.eq(tly, 1, "top")
			fw.eq(bottomRight, "BOTTOMRIGHT", "second point")
			fw.eq(brx, 1, "right")
			fw.eq(bry, -1, "bottom")
		end
	end)

	fw.it("has its saved colour and opacity on the first load, before any settings change", function()
		Login({ BorderColor = { 0.1, 0.2, 0.3 }, BorderOpacity = 0.5 })

		local r, g, b, a = FindHealthBar().Border:GetBackdropBorderColor()

		fw.eq(r, 0.1, "red")
		fw.eq(g, 0.2, "green")
		fw.eq(b, 0.3, "blue")
		fw.eq(a, 0.5, "opacity")
	end)

	fw.it("turns an old Border = false into the None style and drops the key", function()
		Login({ Border = false })

		fw.eq(_G.MiniResourceDisplayDB.BorderStyle, "None", "style")
		fw.is_nil(_G.MiniResourceDisplayDB.Border, "old key")

		for _, border in ipairs(FindBorders()) do
			fw.falsy(border:IsShown(), "hidden")
		end
	end)

	fw.it("drops an old Border = true without changing the style", function()
		Login({ Border = true })

		fw.eq(_G.MiniResourceDisplayDB.BorderStyle, "Pixel", "style")
		fw.is_nil(_G.MiniResourceDisplayDB.Border, "old key")
	end)

	fw.it("draws a registered border file at the saved size after a Reload", function()
		local context = Login(nil)
		local lsm = LibStub("LibSharedMedia-3.0", true)
		local path = "Interface\\AddOns\\Test\\Border.tga"

		lsm:Register("border", "MiniResourceDisplay Test Border", path)

		_G.MiniResourceDisplayDB.BorderStyle = "MiniResourceDisplay Test Border"
		_G.MiniResourceDisplayDB.BorderSize = 5
		context.Addon:Reload()

		local backdrop = FindHealthBar().Border:GetBackdrop()

		fw.eq(backdrop.edgeFile, path, "edge file")
		fw.eq(backdrop.edgeSize, 5, "edge size")
	end)

	fw.it("keeps the colour when a Reload swaps the border file", function()
		local context = Login({ BorderColor = { 0.4, 0.5, 0.6 } })

		local lsm = LibStub("LibSharedMedia-3.0", true)
		lsm:Register("border", "MiniResourceDisplay Swap Border", "Interface\\AddOns\\Test\\Swap.tga")

		-- The client drops the colour whenever the backdrop is replaced.
		local border = FindHealthBar().Border
		local setBackdrop = border.SetBackdrop
		border.SetBackdrop = function(self, backdrop)
			setBackdrop(self, backdrop)
			self.__backdropBorderColor = nil
		end

		_G.MiniResourceDisplayDB.BorderStyle = "MiniResourceDisplay Swap Border"
		context.Addon:Reload()

		local r, g, b = border:GetBackdropBorderColor()

		fw.eq(r, 0.4, "red")
		fw.eq(g, 0.5, "green")
		fw.eq(b, 0.6, "blue")
	end)

	fw.it("draws the pixel line for a name that is not registered", function()
		local context = Login(nil)

		_G.MiniResourceDisplayDB.BorderStyle = "MiniResourceDisplay Never Registered Border"
		context.Addon:Reload()

		fw.eq(FindHealthBar().Border:GetBackdrop().edgeFile, PIXEL, "edge file")
	end)

	fw.it("extends outward by its size on every side, and applies the colour and opacity", function()
		local context = Login(nil)

		_G.MiniResourceDisplayDB.BorderSize = 4
		_G.MiniResourceDisplayDB.BorderColor = { 0.7, 0.8, 0.9 }
		_G.MiniResourceDisplayDB.BorderOpacity = 0.25
		context.Addon:Reload()

		local border = FindPowerBar().Border
		local _, tlx, tly = Point(border, 1)
		local _, brx, bry = Point(border, 2)

		fw.eq(tlx, -4, "left")
		fw.eq(tly, 4, "top")
		fw.eq(brx, 4, "right")
		fw.eq(bry, -4, "bottom")

		local r, g, b, a = border:GetBackdropBorderColor()
		fw.eq(r, 0.7, "red")
		fw.eq(g, 0.8, "green")
		fw.eq(b, 0.9, "blue")
		fw.eq(a, 0.25, "opacity")
	end)

	fw.it("clamps a saved size that is out of range", function()
		local context = Login(nil)

		_G.MiniResourceDisplayDB.BorderSize = 99
		context.Addon:Reload()

		local border = FindHealthBar().Border
		local _, tlx = Point(border, 1)

		fw.eq(border:GetBackdrop().edgeSize, 5, "edge size")
		fw.eq(tlx, -5, "left")
	end)

	fw.it("hides and shows every border as the style changes", function()
		local context = Login(nil)

		_G.MiniResourceDisplayDB.BorderStyle = "None"
		context.Addon:Reload()

		for _, border in ipairs(FindBorders()) do
			fw.falsy(border:IsShown(), "hidden")
		end

		_G.MiniResourceDisplayDB.BorderStyle = "Pixel"
		context.Addon:Reload()

		for _, border in ipairs(FindBorders()) do
			fw.truthy(border:IsShown(), "shown again")
		end
	end)

	fw.it("restyles when a border pack registers late", function()
		local context = Login(nil)
		local lsm = LibStub("LibSharedMedia-3.0", true)
		local name = "MiniResourceDisplay Late Border"
		local path = "Interface\\AddOns\\Test\\LateBorder.tga"

		_G.MiniResourceDisplayDB.BorderStyle = name
		context.Addon:Reload()

		fw.eq(FindHealthBar().Border:GetBackdrop().edgeFile, PIXEL, "before")

		lsm:Register("border", name, path)
		WowMock.RunTimers()

		fw.eq(FindHealthBar().Border:GetBackdrop().edgeFile, path, "after")
	end)

	fw.it("puts the text frame above the borders", function()
		Login(nil)

		local container = FindContainer()
		local textFrame

		for _, frame in ipairs(WowMock.Frames) do
			if frame:GetObjectType() == "Frame" and frame:GetParent() == container and frame:GetNumRegions() > 0 then
				textFrame = frame
				break
			end
		end

		fw.not_nil(textFrame, "text frame")
		fw.truthy(textFrame:GetFrameLevel() > FindHealthBar().Border:GetFrameLevel(), "above the health border")
		fw.truthy(textFrame:GetFrameLevel() > FindPowerBar().Border:GetFrameLevel(), "above the power border")
	end)

	fw.it("puts the text frame above a class power box border", function()
		_G.MiniResourceDisplayDB = nil

		local context = harness.Load("MiniResourceDisplay", { class = "ROGUE" })
		_G.UnitPower = function() return 3 end
		_G.UnitPowerMax = function() return 5 end
		harness.Login(context)

		local container = FindContainer()
		local textFrame, box

		for _, frame in ipairs(WowMock.Frames) do
			if frame:GetObjectType() == "Frame" and frame:GetParent() == container and frame:GetNumRegions() > 0 then
				textFrame = frame
			elseif frame:GetObjectType() == "StatusBar" and frame:GetParent():GetParent() == container and frame.Border then
				box = box or frame
			end
		end

		fw.not_nil(textFrame, "text frame")
		fw.not_nil(box, "class power box")
		fw.truthy(textFrame:GetFrameLevel() > box.Border:GetFrameLevel(), "above the box border")
	end)

	fw.it("gives the pet bar the default outline", function()
		Login({ ShowPetBar = true })

		local pet = _G["MiniResourceDisplayPetFrame"]
		local petBar

		for _, frame in ipairs(WowMock.Frames) do
			if petBar == nil and frame:GetObjectType() == "StatusBar" and frame:GetParent() == pet then
				petBar = frame
			end
		end

		fw.not_nil(petBar, "pet health bar")

		local backdrop = petBar.Border:GetBackdrop()
		fw.eq(backdrop.edgeFile, PIXEL, "edge file")
		fw.eq(backdrop.edgeSize, 1, "edge size")
		fw.truthy(petBar.Border:IsShown(), "shown")
	end)
end)

fw.describe("Border gaps between rows", function()
	local function Login(saved)
		_G.MiniResourceDisplayDB = saved

		local context = harness.Load("MiniResourceDisplay")
		harness.Login(context)

		return context
	end

	---How far below the health bar the power row starts.
	local function RowGap()
		local _, _, _, _, y = FindPowerBar():GetPoint(1)

		return -y
	end

	fw.it("leaves the default layout unchanged at size 1", function()
		Login(nil)

		fw.eq(RowGap(), 0, "gap")
		fw.eq(FindContainer():GetHeight(), DEFAULT_HEIGHT, "container height")
	end)

	fw.it("adds nothing to a spacing the user set, at size 1", function()
		Login({ Gap = 3 })

		fw.eq(RowGap(), 3, "gap")
		fw.eq(FindContainer():GetHeight(), DEFAULT_HEIGHT + 3, "container height")
	end)

	fw.it("widens the gap at size 5 so the borders stay clear of the neighbour", function()
		local context = Login(nil)

		_G.MiniResourceDisplayDB.BorderSize = 5
		context.Addon:Reload()

		fw.eq(RowGap(), 8, "gap")
		fw.truthy(RowGap() >= FindHealthBar().Border:GetBackdrop().edgeSize, "border fits in the gap")
		fw.eq(FindContainer():GetHeight(), DEFAULT_HEIGHT + 8, "container height")
	end)

	fw.it("adds nothing for the None style", function()
		local context = Login(nil)

		_G.MiniResourceDisplayDB.BorderSize = 5
		_G.MiniResourceDisplayDB.BorderStyle = "None"
		context.Addon:Reload()

		fw.eq(RowGap(), 0, "gap")
		fw.eq(FindContainer():GetHeight(), DEFAULT_HEIGHT, "container height")
	end)

	fw.it("counts only the shown rows when the order puts class power first", function()
		_G.MiniResourceDisplayDB = {
			BarOrder = { "ClassPower", "Health", "Power", "Stagger" },
			ShowPower = false,
			BorderSize = 5,
		}

		local context = harness.Load("MiniResourceDisplay", { class = "ROGUE" })
		_G.UnitPower = function() return 3 end
		_G.UnitPowerMax = function() return 5 end
		harness.Login(context)

		-- Health and class power, one gap of 8 between them, and the padding.
		fw.eq(FindContainer():GetHeight(), 15 + 10 + 8 + 2 * 2, "container height")
	end)

	fw.it("keeps an old centred position converting from the height it had in 2.9.0", function()
		_G.MiniResourceDisplayDB = {
			Point = "CENTER",
			RelativeTo = "UIParent",
			RelativePoint = "CENTER",
			X = 0,
			Y = -140,
			BorderSize = 5,
		}

		local context = harness.Load("MiniResourceDisplay")
		harness.Login(context)

		fw.eq(MiniResourceDisplayDB.Point, "TOP", "anchored by the top")
		fw.eq(MiniResourceDisplayDB.Y, -140 + DEFAULT_HEIGHT / 2, "converted with the old height")
	end)
end)

---For a druid the mana bar is made just before the power bar, so it is the second-to-last
---StatusBar on the container.
---@return table?
local function FindShapeshiftManaBar()
	local container = FindContainer()
	local bars = {}

	for _, frame in ipairs(WowMock.Frames) do
		if frame:GetObjectType() == "StatusBar" and frame:GetParent() == container then
			bars[#bars + 1] = frame
		end
	end

	return bars[#bars - 1]
end

---A druid has no stagger text, so the mana text is the third font string centred on a bar.
---@param container table? defaults to the player's container
---@return table?
local function FindShapeshiftManaText(container)
	local bar, text = FindStaggerBar(container)

	return bar and text
end

---The shown row stacked directly under the anchor.
---@return table?
local function FindRowUnder(anchor)
	for _, frame in ipairs(WowMock.Frames) do
		if frame:GetParent() == FindContainer() and frame:IsShown() then
			local point, relativeTo, relativePoint = frame:GetPoint(1)

			if relativeTo == anchor and point == "TOPLEFT" and relativePoint == "BOTTOMLEFT" then
				return frame
			end
		end
	end
end

fw.describe("Shapeshift mana", function()
	local MANA_VALUE = 80
	local MANA_MAX = 200
	local mana = MANA_VALUE

	---Combo points read 3 of 5, so cat form adds that row.
	---@param saved table? saved variables before login
	---@param stage function? runs after load and before login
	local function Login(saved, stage)
		_G.MiniResourceDisplayDB = saved
		mana = MANA_VALUE

		local context = harness.Load("MiniResourceDisplay", { class = "DRUID" })
		local manaType = _G.Enum.PowerType.Mana

		_G.UnitPower = function(_, powerType)
			return powerType == manaType and mana or 3
		end
		_G.UnitPowerMax = function(_, powerType)
			return powerType == manaType and MANA_MAX or 5
		end
		_G.UnitPowerType = function()
			return 0, "MANA"
		end

		if stage then stage() end

		harness.Login(context)

		return context
	end

	local function CatForm()
		_G.UnitPowerType = function()
			return 3, "ENERGY"
		end
		WowMock.FireEvent("UNIT_DISPLAYPOWER", "player")
	end

	local function CasterForm()
		_G.UnitPowerType = function()
			return 0, "MANA"
		end
		WowMock.FireEvent("UNIT_DISPLAYPOWER", "player")
	end

	local function Anchor(frame)
		local point, relativeTo, relativePoint, x, y = frame:GetPoint(1)

		return point, relativeTo, relativePoint, x, y
	end

	fw.it("is off by default, so cat form only adds the class power row", function()
		Login(nil)

		local db = _G.MiniResourceDisplayDB
		local height = FindContainer():GetHeight()

		fw.eq(db.ShapeshiftMana.Enabled, false, "default")

		CatForm()

		fw.falsy(FindShapeshiftManaBar():IsShown(), "hidden")
		fw.eq(FindContainer():GetHeight(), height + db.ClassPower.Height, "grew by the class power row alone")
	end)

	fw.it("hangs below the power bar in cat form and grows the display downward", function()
		Login({ ShapeshiftMana = { Enabled = true, Gap = 3 } })

		local db = _G.MiniResourceDisplayDB
		local container = FindContainer()
		local top = TopEdge(container)
		local height = container:GetHeight()

		fw.falsy(FindShapeshiftManaBar():IsShown(), "hidden in a mana form")

		CatForm()

		local bar = FindShapeshiftManaBar()
		local point, relativeTo, relativePoint, x, y = Anchor(bar)

		fw.truthy(bar:IsShown(), "shown")
		fw.eq(point, "TOPLEFT", "point")
		fw.truthy(relativeTo == FindPowerBar(), "anchored to the power bar")
		fw.eq(relativePoint, "BOTTOMLEFT", "below it")
		fw.eq(x, 0, "x")
		fw.eq(y, -3, "its own gap down")
		fw.eq(bar:GetHeight(), 6, "default height")
		fw.not_nil(FindRowUnder(bar), "the class power row hangs from the mana bar")
		fw.eq(container:GetHeight(), height + 6 + 3 + db.ClassPower.Height, "grew by both rows")
		fw.eq(TopEdge(container), top, "top edge did not move")

		CasterForm()

		fw.falsy(bar:IsShown(), "hidden again")
		fw.eq(container:GetHeight(), height, "shrank back")
		fw.eq(TopEdge(container), top, "top edge still did not move")
	end)

	fw.it("sits above the power bar with its own gap between them", function()
		Login({ ShapeshiftMana = { Enabled = true, Position = "Above", Gap = 4 }, Gap = 1 })
		CatForm()

		local bar = FindShapeshiftManaBar()
		local _, manaAnchor, _, _, manaY = Anchor(bar)
		local _, powerAnchor, powerPoint, _, powerY = Anchor(FindPowerBar())

		fw.truthy(manaAnchor == FindHealthBar(), "mana under health")
		fw.eq(manaY, -1, "the normal gap above it")
		fw.truthy(powerAnchor == bar, "power under mana")
		fw.eq(powerPoint, "BOTTOMLEFT", "below it")
		fw.eq(powerY, -4, "its own gap down")
	end)

	fw.it("adds the border's extra room to its gap, as between other rows", function()
		Login({ ShapeshiftMana = { Enabled = true }, BorderSize = 5 })
		CatForm()

		local _, _, _, _, y = Anchor(FindShapeshiftManaBar())

		fw.eq(y, -8, "gap widened for the borders")
	end)

	fw.it("lays over the bottom of the power bar inside it, without changing the height", function()
		Login({ ShapeshiftMana = { Enabled = true, Position = "Inside", Height = 30 } })

		local db = _G.MiniResourceDisplayDB

		CatForm()

		local bar = FindShapeshiftManaBar()
		local point, relativeTo, relativePoint, x, y = bar:GetPoint(1)
		local lastPoint, lastRelativeTo, lastRelativePoint = bar:GetPoint(2)

		fw.truthy(bar:IsShown(), "shown")
		fw.eq(point, "BOTTOMLEFT", "first point")
		fw.truthy(relativeTo == FindPowerBar(), "on the power bar")
		fw.eq(relativePoint, "BOTTOMLEFT", "its bottom left")
		fw.eq(x, 0, "x")
		fw.eq(y, 0, "y")
		fw.eq(lastPoint, "BOTTOMRIGHT", "second point")
		fw.truthy(lastRelativeTo == FindPowerBar(), "second point on the power bar")
		fw.eq(lastRelativePoint, "BOTTOMRIGHT", "its bottom right")
		fw.eq(bar:GetHeight(), db.Height, "no taller than the power bar")
		fw.eq(FindContainer():GetHeight(), DEFAULT_HEIGHT + db.ClassPower.Height, "no room made for it")
		fw.truthy(FindRowUnder(FindPowerBar()) ~= bar, "the class power row still hangs from the power bar")
	end)

	fw.it("draws over the power bar and under the text", function()
		Login({ ShapeshiftMana = { Enabled = true, Position = "Inside", Text = "Value" } })
		CatForm()

		local bar = FindShapeshiftManaBar()
		local text = FindShapeshiftManaText()

		fw.truthy(bar:GetFrameLevel() > FindPowerBar():GetFrameLevel() + 1, "above the power bar and its cost overlay")
		fw.truthy(text:GetParent():GetFrameLevel() > bar.Border:GetFrameLevel(), "text above its border")
	end)

	fw.it("keeps the Classic power tick above the mana bar and under the borders", function()
		Login({ ShapeshiftMana = { Enabled = true, Position = "Inside" } }, function()
			_G.WOW_PROJECT_ID = _G.WOW_PROJECT_CLASSIC
		end)
		CatForm()

		local power = FindPowerBar()
		local tick

		for _, frame in ipairs(WowMock.Frames) do
			if frame:GetObjectType() == "Frame" and frame:GetParent() == power and frame ~= power.Border then
				tick = frame
			end
		end

		local level = tick and tick:GetFrameLevel()

		fw.not_nil(tick, "tick frame")
		fw.truthy(level > FindShapeshiftManaBar():GetFrameLevel(), "above the mana bar")
		fw.truthy(level < power.Border:GetFrameLevel(), "under the power border")
		fw.truthy(level < FindShapeshiftManaBar().Border:GetFrameLevel(), "under the mana border")
	end)

	fw.it("takes the top row above the power bar when Power is first", function()
		Login({
			ShapeshiftMana = { Enabled = true, Position = "Above", Gap = 4 },
			BarOrder = { "Power", "Health", "Stagger", "ClassPower" },
			Gap = 1,
		})
		CatForm()

		local db = _G.MiniResourceDisplayDB
		local bar = FindShapeshiftManaBar()
		local point, relativeTo, relativePoint, x, y = Anchor(bar)
		local _, powerAnchor, powerPoint, _, powerY = Anchor(FindPowerBar())

		fw.eq(point, "TOPLEFT", "point")
		fw.truthy(relativeTo == FindContainer(), "on the container")
		fw.eq(relativePoint, "TOPLEFT", "at the top")
		fw.eq(x, db.Padding, "inset by the padding")
		fw.eq(y, -db.Padding, "no gap above the first row")
		fw.truthy(powerAnchor == bar, "power under mana")
		fw.eq(powerPoint, "BOTTOMLEFT", "below it")
		fw.eq(powerY, -4, "the mana gap down")

		-- Mana, its gap, power, then health and class power one normal gap apart, and the padding.
		local expected = 6 + 4 + db.Height + 1 + db.Height + 1 + db.ClassPower.Height + db.Padding * 2
		fw.eq(FindContainer():GetHeight(), expected, "no gap counted above the first row")
	end)

	fw.it("hangs from the power bar at the manual offset, without changing the height", function()
		Login({ ShapeshiftMana = { Enabled = true, Position = "Manual", OffsetY = 12 } })
		CatForm()

		local bar = FindShapeshiftManaBar()
		local point, relativeTo, relativePoint, x, y = bar:GetPoint(1)

		fw.truthy(bar:IsShown(), "shown")
		fw.eq(point, "TOPLEFT", "point")
		fw.truthy(relativeTo == FindPowerBar(), "on the power bar")
		fw.eq(relativePoint, "BOTTOMLEFT", "from its bottom edge")
		fw.eq(x, 0, "x")
		fw.eq(y, 12, "offset up")
		fw.eq(FindContainer():GetHeight(), DEFAULT_HEIGHT + _G.MiniResourceDisplayDB.ClassPower.Height, "no room made for it")
	end)

	fw.it("follows the power bar when the order puts it first or last", function()
		local context = Login({ ShapeshiftMana = { Enabled = true }, BarOrder = { "Power", "Health", "Stagger", "ClassPower" } })
		CatForm()

		local bar = FindShapeshiftManaBar()
		local _, relativeTo = Anchor(bar)
		local _, healthAnchor = Anchor(FindHealthBar())

		fw.truthy(relativeTo == FindPowerBar(), "under the power bar at the top")
		fw.truthy(healthAnchor == bar, "health under the mana bar")

		_G.MiniResourceDisplayDB.BarOrder = { "Health", "ClassPower", "Stagger", "Power" }
		context.Addon:Reload()

		_, relativeTo = Anchor(bar)
		fw.truthy(relativeTo == FindPowerBar(), "under the power bar at the bottom")
		fw.is_nil(FindRowUnder(bar), "nothing under it")
	end)

	fw.it("hides with the power bar", function()
		local context = Login({ ShapeshiftMana = { Enabled = true } })
		CatForm()

		local db = _G.MiniResourceDisplayDB
		db.ShowPower = false
		context.Addon:Reload()

		fw.falsy(FindShapeshiftManaBar():IsShown(), "hidden")
		fw.eq(FindContainer():GetHeight(), 15 + db.ClassPower.Height + 2 * 2, "no room made for it")
	end)

	fw.it("is never made for another class, or for the pet bar", function()
		_G.MiniResourceDisplayDB = { ShapeshiftMana = { Enabled = true, Text = "Value" }, ShowPetBar = true }

		local context = harness.Load("MiniResourceDisplay", { class = "WARRIOR" })
		_G.UnitPowerType = function()
			return 1, "RAGE"
		end
		harness.Login(context)

		fw.falsy(context.Addon:HasShapeshiftMana(), "not a druid")
		fw.is_nil(FindShapeshiftManaText(), "no mana bar for a warrior")
		fw.eq(FindContainer():GetHeight(), DEFAULT_HEIGHT, "no room made for one")

		Login({ ShapeshiftMana = { Enabled = true, Text = "Value" }, ShowPetBar = true })
		CatForm()

		fw.is_nil(FindShapeshiftManaText(_G["MiniResourceDisplayPetFrame"]), "none on the pet bar")
	end)

	fw.it("follows a mana change while the power bar shows energy", function()
		Login({ ShapeshiftMana = { Enabled = true } })
		CatForm()

		local bar = FindShapeshiftManaBar()
		local min, max = bar:GetMinMaxValues()

		fw.eq(bar:GetValue(), MANA_VALUE, "mana")
		fw.eq(min, 0, "starts at zero")
		fw.eq(max, MANA_MAX, "ranged on max mana")

		mana = 60
		WowMock.FireEvent("UNIT_POWER_FREQUENT", "player", "MANA")

		fw.eq(bar:GetValue(), 60, "new mana")
	end)

	fw.it("shows no text, the value, or a percentage as chosen", function()
		local context = Login({ ShapeshiftMana = { Enabled = true } })
		CatForm()

		local db = _G.MiniResourceDisplayDB
		local text = FindShapeshiftManaText()

		fw.falsy(text:IsShown(), "None by default")

		db.ShapeshiftMana.Text = "Value"
		db.ShowText = false
		context.Addon:Reload()

		fw.truthy(text:IsShown(), "shown even with Show text off")
		fw.eq(text:GetText(), "80/200", "current and max")

		local manaType = _G.Enum.PowerType.Mana
		_G.UnitPowerPercent = function(_, powerType)
			return powerType == manaType and 40 or 0
		end

		db.ShapeshiftMana.Text = "Percent"
		context.Addon:Reload()

		fw.eq(text:GetText(), "40%", "the client's mana percent")
	end)

	fw.it("takes its own text size", function()
		Login({ ShapeshiftMana = { Enabled = true, Text = "Value", FontSize = 14 } })
		CatForm()

		local _, size = FindShapeshiftManaText():GetFont()

		fw.eq(size, 14, "size")
	end)

	fw.it("passes a secret mana straight to the bar", function()
		Login({ ShapeshiftMana = { Enabled = true } })
		CatForm()

		-- Minted after the load, which installs a fresh mock and forgets earlier secrets.
		local secret = WowMock.MakeSecret(70)
		local secretMax = WowMock.MakeSecret(200)
		local manaType = _G.Enum.PowerType.Mana

		_G.UnitPower = function(_, powerType)
			return powerType == manaType and secret or 3
		end
		_G.UnitPowerMax = function(_, powerType)
			return powerType == manaType and secretMax or 5
		end

		local ok, err = pcall(WowMock.FireEvent, "UNIT_POWER_FREQUENT", "player", "MANA")
		fw.truthy(ok, "secret mana: " .. tostring(err))

		local bar = FindShapeshiftManaBar()
		local _, max = bar:GetMinMaxValues()

		fw.truthy(rawequal(bar:GetValue(), secret), "secret handed to SetValue")
		fw.truthy(rawequal(max, secretMax), "secret max handed to SetMinMaxValues")
	end)

	fw.it("has the mana colour on the first load, before any settings change", function()
		Login({ ShapeshiftMana = { Enabled = true } })

		local r, g, b = FindShapeshiftManaBar():GetStatusBarColor()

		-- WowMock's PowerBarColor answers every power type with the same generic shade.
		fw.eq(r, 0.5, "red")
		fw.eq(g, 0.5, "green")
		fw.eq(b, 0.5, "blue")
	end)

	fw.it("keeps its colour when a Reload swaps the texture", function()
		local context = Login({ ShapeshiftMana = { Enabled = true } })
		local lsm = LibStub("LibSharedMedia-3.0", true)

		lsm:Register("statusbar", "MiniResourceDisplay Mana Texture", "Interface\\AddOns\\Test\\Mana.tga")
		_G.MiniResourceDisplayDB.Texture = "MiniResourceDisplay Mana Texture"
		context.Addon:Reload()

		local r = FindShapeshiftManaBar():GetStatusBarColor()

		fw.eq(r, 0.5, "red")
	end)

	fw.it("takes the configured border", function()
		local context = Login({ ShapeshiftMana = { Enabled = true } })
		local border = FindShapeshiftManaBar().Border

		fw.eq(border:GetBackdrop().edgeFile, "Interface\\Buttons\\WHITE8X8", "pixel edge")
		fw.truthy(border:IsShown(), "shown")

		_G.MiniResourceDisplayDB.BorderStyle = "None"
		context.Addon:Reload()

		fw.falsy(border:IsShown(), "hidden with None")
	end)

	fw.it("moves an old centred druid position by the height it had before the mana row", function()
		_G.MiniResourceDisplayDB = {
			Point = "CENTER",
			RelativeTo = "UIParent",
			RelativePoint = "CENTER",
			X = 0,
			Y = -140,
			ShapeshiftMana = { Enabled = true },
		}

		local context = harness.Load("MiniResourceDisplay", { class = "DRUID" })
		_G.UnitPower = function() return 3 end
		_G.UnitPowerMax = function() return 5 end
		_G.UnitPowerType = function() return 3, "ENERGY" end
		harness.Login(context)

		local db = _G.MiniResourceDisplayDB
		local legacyHeight = DEFAULT_HEIGHT + db.ClassPower.Height

		fw.truthy(FindShapeshiftManaBar():IsShown(), "mana row shown")
		fw.eq(FindContainer():GetHeight(), legacyHeight + db.ShapeshiftMana.Height, "mana row counted in the height")
		fw.eq(db.Point, "TOP", "saved point")
		fw.eq(db.Y, -140 + legacyHeight / 2, "top edge where the 2.9.0 display had it")
	end)
end)

fw.describe("Hide when mounted", function()
	local mounted, onTaxi

	local function Login(saved)
		_G.MiniResourceDisplayDB = saved

		local context = harness.Load("MiniResourceDisplay")
		_G.IsMounted = function()
			return mounted
		end
		_G.UnitOnTaxi = function(unit)
			return unit == "player" and onTaxi
		end
		harness.Login(context)

		return context
	end

	local function EnterCombat()
		WowMock.State.InCombat = true
		WowMock.FireEvent("PLAYER_REGEN_DISABLED")
	end

	fw.before_each(function()
		mounted, onTaxi = false, false
	end)

	fw.it("is off by default, so mounting changes nothing", function()
		Login(nil)
		EnterCombat()

		mounted = true
		WowMock.FireEvent("PLAYER_MOUNT_DISPLAY_CHANGED")

		fw.eq(_G.MiniResourceDisplayDB.HideWhenMounted, false, "default")
		fw.truthy(FindContainer().IsShowing, "still showing")
	end)

	fw.it("hides on mounting and returns on dismounting", function()
		Login({ HideWhenMounted = true, AlwaysShow = true })
		local container = FindContainer()

		-- The mock's Play runs no scripts, so the frame is shown the way the client would.
		container.FadeIn:GetScript("OnPlay")()

		mounted = true
		WowMock.FireEvent("PLAYER_MOUNT_DISPLAY_CHANGED")

		fw.falsy(container:IsShown(), "hidden while mounted")
		fw.falsy(container.IsShowing, "not fading")

		mounted = false
		WowMock.FireEvent("PLAYER_MOUNT_DISPLAY_CHANGED")

		fw.truthy(FindContainer().IsShowing, "showing again")
	end)

	fw.it("hides the pet bar too", function()
		local realUnitExists = _G.UnitExists
		Login({ HideWhenMounted = true, AlwaysShow = true, ShowPetBar = true })
		_G.UnitExists = function()
			return true
		end
		WowMock.FireEvent("UNIT_PET", "player")

		local pet = _G["MiniResourceDisplayPetFrame"]
		fw.truthy(pet.IsShowing, "showing before mounting")

		mounted = true
		WowMock.FireEvent("PLAYER_MOUNT_DISPLAY_CHANGED")

		_G.UnitExists = realUnitExists

		fw.falsy(pet.IsShowing, "pet bar hidden")
	end)

	fw.it("stays hidden through combat and other updates", function()
		local context = Login({ HideWhenMounted = true })

		mounted = true
		WowMock.FireEvent("PLAYER_MOUNT_DISPLAY_CHANGED")
		EnterCombat()
		fw.falsy(FindContainer().IsShowing, "hidden after entering combat")

		for _, event in ipairs({ "UNIT_DISPLAYPOWER", "UNIT_MAXPOWER", "PLAYER_ENTERING_WORLD" }) do
			WowMock.FireEvent(event, "player")
			fw.falsy(FindContainer().IsShowing, "hidden after " .. event)
		end

		context.Addon:Reload()
		fw.falsy(FindContainer().IsShowing, "hidden after a reload")
	end)

	fw.it("is hidden from the start when logging in mounted", function()
		mounted = true
		Login({ HideWhenMounted = true, AlwaysShow = true })

		fw.falsy(FindContainer().IsShowing, "hidden")
	end)

	fw.it("applies a toggle at once while mounted", function()
		mounted = true
		local context = Login({ AlwaysShow = true })

		_G.MiniResourceDisplayDB.HideWhenMounted = true
		context.Addon:Reload()

		fw.falsy(FindContainer().IsShowing, "hidden")

		_G.MiniResourceDisplayDB.HideWhenMounted = false
		context.Addon:Reload()

		fw.truthy(FindContainer().IsShowing, "showing again")
	end)

	fw.it("does not fade out from full alpha after dismounting out of combat", function()
		Login({ HideWhenMounted = true })
		EnterCombat()

		mounted = true
		WowMock.FireEvent("PLAYER_MOUNT_DISPLAY_CHANGED")
		WowMock.State.InCombat = false
		WowMock.FireEvent("PLAYER_REGEN_ENABLED")
		mounted = false
		WowMock.FireEvent("PLAYER_MOUNT_DISPLAY_CHANGED")

		fw.falsy(FindContainer().FadeOut:IsPlaying(), "no fade out")
	end)

	for _, event in ipairs({ "PLAYER_CONTROL_LOST", "PLAYER_CONTROL_GAINED" }) do
		fw.it("catches a flight path that only reports after " .. event, function()
			Login({ HideWhenMounted = true, AlwaysShow = true })
			local takingOff = event == "PLAYER_CONTROL_LOST"

			onTaxi = not takingOff
			WowMock.FireEvent("UNIT_FLAGS", "player")
			WowMock.FireEvent(event)
			onTaxi = takingOff
			WowMock.RunTimers()

			fw.eq(FindContainer().IsShowing, not takingOff, "follows the late answer")
		end)

		fw.it("updates straight away on " .. event, function()
			Login({ HideWhenMounted = true, AlwaysShow = true })

			onTaxi = true
			WowMock.FireEvent(event)

			fw.falsy(FindContainer().IsShowing, "hidden")
		end)
	end

	fw.it("follows a flight path on UNIT_FLAGS", function()
		Login({ HideWhenMounted = true, AlwaysShow = true })

		onTaxi = true
		WowMock.FireEvent("UNIT_FLAGS", "player")

		fw.falsy(FindContainer().IsShowing, "hidden in flight")

		onTaxi = false
		WowMock.FireEvent("UNIT_FLAGS", "player")

		fw.truthy(FindContainer().IsShowing, "showing after landing")
	end)

	fw.it("copes with a client that has neither API", function()
		local context = Login({ HideWhenMounted = true, AlwaysShow = true })

		_G.IsMounted = nil
		_G.UnitOnTaxi = nil
		context.Addon:Reload()

		fw.truthy(FindContainer().IsShowing, "showing")
	end)
end)
