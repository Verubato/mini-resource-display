local addonName, addon = ...
---@type MiniFramework
local mini = addon.Framework
local LSM = LibStub and LibStub("LibSharedMedia-3.0", true)
local eventsFrame
-- The "Blizzard" entry is a sentinel name rather than a file LSM can resolve.
local fallbackTexture = "Interface\\TARGETINGFRAME\\UI-StatusBar"
addon.BlizzardStatusBarTexture = fallbackTexture
local smoothing = Enum and Enum.StatusBarInterpolation and Enum.StatusBarInterpolation.ExponentialEaseOut
---@type Db
local db

-- Read at addon load so a test can stub the API after the file loads.
local GetSpellPowerCost

local playerGroup
local petGroup
local mediaSubscribed = false
local textureRefreshQueued = false

-- Blood, unholy, frost, death, in GetRuneType's own order.
local RUNE_TYPE_COLORS = {
	{ 0.77, 0.12, 0.23 },
	{ 0.20, 0.80, 0.20 },
	{ 0.10, 0.70, 0.90 },
	{ 0.55, 0.55, 0.55 },
}

-- Retail spec id to its tree's RUNE_TYPE_COLORS entry.
local SPEC_RUNE_COLOR_INDEX = {
	[250] = 1, -- Blood
	[252] = 2, -- Unholy
	[251] = 3, -- Frost
}

local RUNE_UPDATE_INTERVAL = 0.1

-- At size 1 this draws a 1px outline.
local PIXEL_BORDER = "Interface\\Buttons\\WHITE8X8"

local BORDER_LEVEL_OFFSET = 10

-- Above a class power box's border, the highest frame in a group.
local TEXT_FRAME_LEVEL = BORDER_LEVEL_OFFSET + 4

local CAST_EVENTS = {
	"UNIT_SPELLCAST_START",
	"UNIT_SPELLCAST_STOP",
	"UNIT_SPELLCAST_FAILED",
	"UNIT_SPELLCAST_INTERRUPTED",
	"UNIT_SPELLCAST_SUCCEEDED",
}

local BREWMASTER_SPEC_ID = 268

local MANA = (Enum and Enum.PowerType and Enum.PowerType.Mana) or 0

-- Enum.PowerType field names, as UNIT_POWER_UPDATE/FREQUENT's own powerToken argument spells them.
local POWER_TOKEN_BY_FIELD = {
	ComboPoints = "COMBO_POINTS",
	HolyPower = "HOLY_POWER",
	Chi = "CHI",
	SoulShards = "SOUL_SHARDS",
	ArcaneCharges = "ARCANE_CHARGES",
	Essence = "ESSENCE",
	BurningEmbers = "BURNING_EMBERS",
	ShadowOrbs = "SHADOW_ORBS",
}

-- How far below each anchor point the top edge sits, as a share of the frame's height.
local POINT_TOP_OFFSET = {
	TOPLEFT = 0, TOP = 0, TOPRIGHT = 0,
	LEFT = 0.5, CENTER = 0.5, RIGHT = 0.5,
	BOTTOMLEFT = 1, BOTTOM = 1, BOTTOMRIGHT = 1,
}

-- The point on the top edge in line with each anchor point.
local TOP_POINT = {
	TOPLEFT = "TOPLEFT", TOP = "TOP", TOPRIGHT = "TOPRIGHT",
	LEFT = "TOPLEFT", CENTER = "TOP", RIGHT = "TOPRIGHT",
	BOTTOMLEFT = "TOPLEFT", BOTTOM = "TOP", BOTTOMRIGHT = "TOPRIGHT",
}

---Hoisted because an inline comparator is a fresh closure per sort, and this one can sort ten
---times a second.
local function CompareRuneReadiness(a, b)
	if a.Ready ~= b.Ready then
		return a.Ready
	end

	return a.Remaining < b.Remaining
end

local function GetConfiguredTexture()
	if db.Texture == "Blizzard" then
		return fallbackTexture
	end

	local texture

	if LSM then
		texture = LSM:Fetch("statusbar", db.Texture)
	end

	return texture or fallbackTexture
end

---Re-applies the configured texture to whichever bar groups have loaded, so a texture pack
---that registers after login corrects the bars.
local function RefreshTextures()
	if playerGroup then
		playerGroup:UpdateTextures()
		playerGroup:UpdateBorders()
	end

	if petGroup then
		petGroup:UpdateTextures()
		petGroup:UpdateBorders()
	end
end

---Runs the texture refresh once at the end of the frame however many times it is asked for in
---one, since LibSharedMedia fires once per registered entry and a media pack registers its
---whole set inside a single frame.
local function QueueTextureRefresh()
	if textureRefreshQueued then
		return
	end

	textureRefreshQueued = true

	C_Timer.After(0, function()
		textureRefreshQueued = false
		RefreshTextures()
	end)
end

---db.Texture holds a LibSharedMedia name, resolved live through Fetch, so both a texture pack
---registering late and a global statusbar override change what the bars should draw.
local function EnsureMediaSubscription()
	if mediaSubscribed then
		return
	end

	if not LSM or not LSM.RegisterCallback then
		return
	end

	mediaSubscribed = true

	LSM.RegisterCallback(addon, "LibSharedMedia_Registered", QueueTextureRefresh)
	LSM.RegisterCallback(addon, "LibSharedMedia_SetGlobal", QueueTextureRefresh)
end

---An unregistered name draws the pixel line until the media callback restyles it.
local function GetConfiguredBorder()
	local style = db.BorderStyle

	if style == "None" then
		return nil
	end

	if style == "Pixel" or not LSM then
		return PIXEL_BORDER
	end

	return LSM:Fetch("border", style, true) or PIXEL_BORDER
end

local function GetBorderSize()
	return mini:ClampInt(db.BorderSize, 1, 5, 1)
end

---Borders reach their size outside each bar, so two neighbours need twice that between them.
---Size 1 adds nothing, so the default outline keeps its layout.
local function GetBorderGapExtra()
	if not GetConfiguredBorder() then
		return 0
	end

	return 2 * (GetBorderSize() - 1)
end

local function CreateBorder(frame)
	local border = CreateFrame("Frame", nil, frame, "BackdropTemplate")

	local lvl = frame.GetFrameLevel and frame:GetFrameLevel() or 0
	border:SetFrameLevel(lvl + BORDER_LEVEL_OFFSET)

	frame.Border = border

	return border
end

local function ApplyBorder(frame)
	local border = frame.Border

	if not border then
		return
	end

	local edgeFile = GetConfiguredBorder()

	if not edgeFile then
		border:Hide()
		return
	end

	local size = GetBorderSize()

	-- Extending by the size keeps the edge just outside the bar, so it never covers it.
	border:ClearAllPoints()
	border:SetPoint("TOPLEFT", frame, -size, size)
	border:SetPoint("BOTTOMRIGHT", frame, size, -size)

	border:SetBackdrop({
		edgeFile = edgeFile,
		edgeSize = size,
	})

	-- A new backdrop drops the colour, so it goes on after.
	local color = db.BorderColor
	border:SetBackdropBorderColor(
		(color and color[1]) or 0,
		(color and color[2]) or 0,
		(color and color[3]) or 0,
		db.BorderOpacity or 1
	)

	border:Show()
end

local function CreateBackground(statusBar)
	local background = statusBar:CreateTexture(nil, "BACKGROUND")
	background:SetAllPoints(true)

	return background
end

local function SetBarColor(bar, r, g, b)
	r = r or 1
	g = g or 1
	b = b or 1

	bar:SetStatusBarColor(r, g, b, 1)

	if bar.Background then
		bar.Background:SetVertexColor(0.1, 0.1, 0.1, db.BackgroundOpacity or 1)
	end
end

local function GetPowerColor()
	if db.PowerUseTypeColor then
		local pType = UnitPowerType("player")
		local color = PowerBarColor and PowerBarColor[pType]
		if color and color.r and color.g and color.b then
			return color.r, color.g, color.b
		end
	end

	if db.PowerColor then
		return db.PowerColor[1] or 1, db.PowerColor[2] or 1, db.PowerColor[3] or 1
	end

	return 0.2, 0.6, 1.0
end

local function GetClassColor(unit)
	local _, class = UnitClass(unit)
	local c = class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[class]

	if c then
		return c.r, c.g, c.b
	end
end

local function GetClassPowerColor(token, powerType)
	local cr, cg, cb = GetClassColor("player")

	if cr then
		return cr, cg, cb
	end

	local color = PowerBarColor and (PowerBarColor[POWER_TOKEN_BY_FIELD[token]] or PowerBarColor[powerType])

	if color and color.r and color.g and color.b then
		return color.r, color.g, color.b
	end

	return GetPowerColor()
end

---Mainline runes have no type of their own, so they take the tree colour of the spec
---that spends them.
local function GetRuneColor(runeType, specId)
	if WOW_PROJECT_ID == WOW_PROJECT_MAINLINE then
		local rgb = specId and RUNE_TYPE_COLORS[SPEC_RUNE_COLOR_INDEX[specId]]

		if rgb then
			return rgb[1], rgb[2], rgb[3]
		end

		local cr, cg, cb = GetClassColor("player")

		if cr then
			return cr, cg, cb
		end

		return GetPowerColor()
	end

	local rgb = runeType and RUNE_TYPE_COLORS[runeType]

	if rgb then
		return rgb[1], rgb[2], rgb[3]
	end

	return GetPowerColor()
end

---Whether this character can ever stagger. Class is fixed for the session, so this is checked
---once at setup, and Forever defines UnitStagger with no monks.
---@return boolean
function addon:HasStagger()
	return UnitStagger ~= nil and select(2, UnitClass("player")) == "MONK"
end

---Class is fixed for the session, so this is checked once at setup.
---@return boolean
function addon:HasShapeshiftMana()
	return select(2, UnitClass("player")) == "DRUID"
end

---An unknown saved value falls back to the default rather than hiding the bar.
---@return string
local function GetShapeshiftManaPosition()
	local position = db.ShapeshiftMana.Position

	if position == "Above" or position == "Inside" or position == "Manual" then
		return position
	end

	return "Below"
end

local function IsBrewmaster()
	local _, classToken = UnitClass("player")

	if classToken ~= "MONK" then
		return false
	end

	return addon.ClassPower:CurrentSpecId() == BREWMASTER_SPEC_ID
end

---Whether this client can tell what a spell costs.
---@return boolean
function addon:HasPowerCostPrediction()
	return GetSpellPowerCost ~= nil
end

---The cost of the spell in the given power type, handed back untouched so a secret passes
---through.
---@param spellID number
---@param powerType number
---@return number?
local function ReadCastCost(spellID, powerType)
	local costs = GetSpellPowerCost(spellID)

	if type(costs) ~= "table" then
		return nil
	end

	for _, entry in ipairs(costs) do
		if not mini:IsSecret(entry.type) and entry.type == powerType then
			return entry.cost
		end
	end

	return nil
end

-- IsMounted leaves out druid travel and flight forms, and flight paths need their own check.
local function IsRiding()
	return (IsMounted and IsMounted()) or (UnitOnTaxi and UnitOnTaxi("player")) or false
end

-- A live client raises on an event name it doesn't know, so a name this addon added for a
-- flavour that might not have it goes through here instead of a bare RegisterEvent.
local function RegisterEventGuarded(frame, event)
	if C_EventUtils and C_EventUtils.IsEventValid then
		if C_EventUtils.IsEventValid(event) then
			frame:RegisterEvent(event)
		end

		return
	end

	pcall(frame.RegisterEvent, frame, event)
end

---Moves a saved position onto the frame's top edge without moving the frame, so a row
---added or removed later grows the display downward.
---@param pos table saved position, rewritten in place
---@param height number the frame's current height
local function AnchorPositionToTop(pos, height)
	local point = pos.Point or "CENTER"
	local topPoint = TOP_POINT[point]

	if not topPoint or topPoint == point then
		return
	end

	pos.Point = topPoint
	pos.Y = (tonumber(pos.Y) or 0) + height * POINT_TOP_OFFSET[point]
end

---A percent needs arithmetic, which a secret forbids, so a secret amount or max health
---shows the plain amount instead.
local function FormatStaggerText(stagger, maxHealth)
	if db.UsePercent and not mini:IsSecret(stagger) and not mini:IsSecret(maxHealth) then
		local pct = 0

		if maxHealth > 0 then
			pct = math.floor((stagger / maxHealth) * 100 + 0.5)
		end

		local fmt = db.HideTextSuffix and "%d" or "%d%%"
		return string.format(fmt, pct)
	end

	local amount = db.HideTextSuffix and stagger or AbbreviateNumbers(stagger)
	return string.format("%s", amount)
end

---The client's own percent API takes a secret power, so only old clients without it do the sum.
local function FormatPowerPercent(unit, powerType, power, max)
	local pct = 0

	if type(UnitPowerPercent) == "function" then
		pct = UnitPowerPercent(unit, powerType, true, (CurveConstants and CurveConstants.ScaleTo100))
	elseif max > 0 then
		pct = math.floor((power / max) * 100 + 0.5)
	end

	local fmt = db.HideTextSuffix and "%d" or "%d%%"
	return string.format(fmt, pct)
end

local function FormatPowerValue(power, max)
	local format = db.PowerTextFormat or "%s/%s"
	local current = db.HideTextSuffix and power or AbbreviateNumbers(power)
	local maximum = db.HideTextSuffix and max or AbbreviateNumbers(max)
	return string.format(format, current, maximum)
end

-- Independent of ShowPower, so a player can hide the power bar and keep the pips.
local function ResolveClassPower()
	if not db.ClassPower.Enabled then
		return nil
	end

	local info = addon.ClassPower:Resolve()

	if not info or db.ClassPower.Show[info.Key] == false then
		return nil
	end

	return info
end

-- Creates a self-contained bar group for a WoW unit.
-- hasPower: whether this group includes a power bar (player=true, pet=false)
-- getPositionDb: function() → table with Point/RelativeTo/RelativePoint/X/Y/Locked
local function CreateBarGroup(unit, containerName, hasPower, getPositionDb)
	local group = {
		unit = unit,
		hasPower = hasPower,
	}

	function group:SetupFadeAnimations()
		local c = self.container
		if c.FadeIn then return end

		c.FadeIn = c:CreateAnimationGroup()

		local fadeInAlpha = c.FadeIn:CreateAnimation("Alpha")
		fadeInAlpha:SetOrder(1)
		fadeInAlpha:SetFromAlpha(0)
		fadeInAlpha:SetToAlpha(1)
		fadeInAlpha:SetSmoothing("OUT")
		c.FadeIn.Alpha = fadeInAlpha

		c.FadeIn:SetScript("OnPlay", function()
			c:Show()
		end)

		c.FadeIn:SetScript("OnFinished", function()
			if c.IsShowing then
				c:SetAlpha(c.TargetAlpha or 1)
			end
		end)

		c.FadeOut = c:CreateAnimationGroup()

		local fadeOutAlpha = c.FadeOut:CreateAnimation("Alpha")
		fadeOutAlpha:SetOrder(1)
		fadeOutAlpha:SetFromAlpha(1)
		fadeOutAlpha:SetToAlpha(0)
		fadeOutAlpha:SetSmoothing("OUT")
		c.FadeOut.Alpha = fadeOutAlpha

		c.FadeOut:SetScript("OnFinished", function()
			if not c.IsShowing then
				c:Hide()
			end
		end)
	end

	function group:FadeTo(show, targetAlpha)
		self:SetupFadeAnimations()

		local c = self.container
		targetAlpha = show and (targetAlpha or 1) or 0

		if c.IsShowing == show and (c.TargetAlpha or 1) == targetAlpha then
			return
		end

		c.IsShowing = show and true or false
		c.TargetAlpha = targetAlpha

		if show then
			if c.FadeOut and c.FadeOut:IsPlaying() then
				c.FadeOut:Stop()
			end

			if c.FadeIn and c.FadeIn.Alpha then
				c.FadeIn.Alpha:SetDuration(db.FadeInDuration or 1)
				c.FadeIn.Alpha:SetFromAlpha(c:GetAlpha())
				c.FadeIn.Alpha:SetToAlpha(targetAlpha)

				c.FadeIn:Stop()
				c.FadeIn:Play()
			else
				c:SetAlpha(targetAlpha)
				c:Show()
			end
		else
			if c.FadeIn and c.FadeIn:IsPlaying() then
				c.FadeIn:Stop()
			end

			if c.FadeOut and c.FadeOut.Alpha then
				c.FadeOut.Alpha:SetDuration(db.FadeOutDuration or 1)
				c.FadeOut.Alpha:SetFromAlpha(1)
				c.FadeOut.Alpha:SetToAlpha(0)

				c.FadeOut:Stop()
				c.FadeOut:Play()
			else
				c:SetAlpha(0)
				c:Hide()
			end
		end
	end

	---@param height number? the height to find the top edge with, the 2.9.0 one when omitted
	function group:ApplyPosition(height)
		local pos = getPositionDb()

		height = height or self.legacyLayoutHeight

		-- Waits for a known height, since that decides where the top edge sits.
		if height then
			AnchorPositionToTop(pos, height)
		end

		mini:ApplyPosition(self.container, pos)
		mini:SetPositionLocked(self.container, pos.Locked)
	end

	function group:UpdateSizes()
		if not self.hasPower and not db.ShowPetBar then
			return
		end

		local pad = db.Padding or 0
		local baseGap = db.Gap or 0
		local gap = baseGap + GetBorderGapExtra()
		local w = (not self.hasPower and db.PetWidth) or db.Width or 150
		local h = (not self.hasPower and db.PetHeight) or db.Height or 15

		local showHealth = not self.hasPower or (db.ShowHealth ~= false)
		local showPower = self.hasPower and (db.ShowPower ~= false)
		local showStagger = self:IsStaggerShown()
		local staggerHeight = db.StaggerHeight or 10
		local showClassPower = self.hasPower and ResolveClassPower() ~= nil
		local cpHeight = db.ClassPower.Height or 10

		local showMana = self:IsShapeshiftManaShown()
		local manaPosition = self.shapeshiftManaBar and GetShapeshiftManaPosition()
		local manaHeight = mini:ClampInt(db.ShapeshiftMana.Height, 2, 30, 6)
		local manaGap = mini:ClampInt(db.ShapeshiftMana.Gap, 0, 20, 0) + GetBorderGapExtra()
		local manaIsRow = manaPosition == "Above" or manaPosition == "Below"

		if manaPosition == "Inside" then
			manaHeight = math.min(manaHeight, h)
		end

		local barRows = {
			{ Key = "Health", Frame = self.healthBar, Height = h, Shown = showHealth },
			{ Key = "Power", Frame = self.powerBar, Height = h, Shown = showPower },
			{ Key = "Stagger", Frame = self.staggerBar, Height = staggerHeight, Shown = showStagger },
			{ Key = "ClassPower", Frame = self.classPowerRow, Height = cpHeight, Shown = showClassPower },
			{ Key = "ShapeshiftMana", Frame = self.shapeshiftManaBar, Height = manaHeight, Shown = showMana },
		}
		local rowByKey = {}

		for _, row in ipairs(barRows) do
			if row.Frame then
				row.Frame:ClearAllPoints()
				row.Frame:SetHeight(row.Height)
				row.Frame:SetShown(row.Shown)
				rowByKey[row.Key] = row
			end
		end

		-- Each row carries the space above it, since the mana row keeps its own gap to the power bar.
		local ordered = {}

		local function Append(row, rowGap)
			row.Gap = #ordered > 0 and rowGap or 0
			ordered[#ordered + 1] = row
		end

		for _, key in ipairs(db.BarOrder) do
			local row = rowByKey[key]

			if row and row.Shown then
				local manaRow = key == "Power" and showMana and manaIsRow and rowByKey.ShapeshiftMana

				if manaRow and manaPosition == "Above" then
					Append(manaRow, gap)
					Append(row, manaGap)
				else
					Append(row, gap)

					if manaRow then
						Append(manaRow, manaGap)
					end
				end
			end
		end

		-- Event handlers call this after a fade-out, so showing the container here would undo the fade.
		self.rowsEmpty = #ordered == 0

		if #ordered > 0 then
			local totalHeight = pad * 2
			local legacyRowHeight = 0
			local legacyRows = 0

			for _, row in ipairs(ordered) do
				totalHeight = totalHeight + row.Gap + row.Height

				-- 2.9.0 had neither of these rows, so a position centred then has to convert without them.
				if row.Key ~= "Stagger" and row.Key ~= "ShapeshiftMana" then
					legacyRows = legacyRows + 1
					legacyRowHeight = legacyRowHeight + row.Height
				end
			end

			self.container:SetSize(w + pad * 2, totalHeight)
			self.layoutHeight = totalHeight

			if legacyRows > 0 then
				self.legacyLayoutHeight = legacyRowHeight + ((legacyRows - 1) * baseGap) + pad * 2
			else
				self.legacyLayoutHeight = totalHeight
			end
		end

		local previous

		for _, row in ipairs(ordered) do
			if previous then
				row.Frame:SetPoint("TOPLEFT", previous, "BOTTOMLEFT", 0, -row.Gap)
				row.Frame:SetPoint("TOPRIGHT", previous, "BOTTOMRIGHT", 0, -row.Gap)
			else
				row.Frame:SetPoint("TOPLEFT", self.container, "TOPLEFT", pad, -pad)
				row.Frame:SetPoint("TOPRIGHT", self.container, "TOPRIGHT", -pad, -pad)
			end

			previous = row.Frame
		end

		-- Neither position is a row, so a Manual bar may overlap the rows below the power bar.
		if showMana and manaPosition == "Inside" then
			self.shapeshiftManaBar:SetPoint("BOTTOMLEFT", self.powerBar, "BOTTOMLEFT", 0, 0)
			self.shapeshiftManaBar:SetPoint("BOTTOMRIGHT", self.powerBar, "BOTTOMRIGHT", 0, 0)
		elseif showMana and manaPosition == "Manual" then
			local offsetY = mini:ClampInt(db.ShapeshiftMana.OffsetY, -200, 200, 0)
			self.shapeshiftManaBar:SetPoint("TOPLEFT", self.powerBar, "BOTTOMLEFT", 0, offsetY)
			self.shapeshiftManaBar:SetPoint("TOPRIGHT", self.powerBar, "BOTTOMRIGHT", 0, offsetY)
		end

		if db.ShowText then
			self.healthText:SetShown(showHealth)
			if self.powerText then self.powerText:SetShown(showPower) end
			if self.staggerText then self.staggerText:SetShown(showStagger) end
		else
			self.healthText:Hide()
			if self.powerText then self.powerText:Hide() end
			if self.staggerText then self.staggerText:Hide() end
		end

		-- Its own text setting, so it ignores Show text.
		if self.shapeshiftManaText then
			local mode = db.ShapeshiftMana.Text
			self.shapeshiftManaText:SetShown(showMana and (mode == "Value" or mode == "Percent"))
		end

		local texts = { self.healthText, self.powerText, self.staggerText, self.shapeshiftManaText }

		for _, text in pairs(texts) do
			if db.FontShadow then
				text:SetShadowOffset(1, -1)
				text:SetShadowColor(0, 0, 0, 1)
			else
				text:SetShadowOffset(0, 0)
			end
		end

		self:UpdateTickerVisibility()
	end

	function group:UpdateHealth()
		local hp = UnitHealth(self.unit) or 0
		local max = UnitHealthMax(self.unit) or 1

		self.healthBar:SetMinMaxValues(0, max)
		self.healthBar:SetValue(hp, smoothing)

		if db.ShowText then
			if db.UsePercent then
				local pct = 0
				if type(UnitHealthPercent) == "function" then
					pct = UnitHealthPercent(self.unit, true, (CurveConstants and CurveConstants.ScaleTo100))
				else
					if max > 0 then
						pct = math.floor((hp / max) * 100 + 0.5)
					end
				end
				local fmt = db.HideTextSuffix and "%d" or "%d%%"
				self.healthText:SetText(string.format(fmt, pct))
			else
				local format = db.HealthTextFormat or "%s/%s"
				local current = db.HideTextSuffix and hp or AbbreviateNumbers(hp)
				local maximum = db.HideTextSuffix and max or AbbreviateNumbers(max)
				self.healthText:SetText(string.format(format, current, maximum))
			end
		end

		self:UpdateAbsorb()
	end

	function group:UpdateAbsorb()
		if not self.overshieldBar then
			return
		end

		-- Hide rather than skip updates entirely, as the incoming heal bar is
		-- updated in the same pass and should keep working with shields off
		local shieldsEnabled = not db.Shield or db.Shield.Enabled ~= false
		self.overshieldBar:SetShown(shieldsEnabled)
		if self.regularAbsorbBar then self.regularAbsorbBar:SetShown(shieldsEnabled) end
		if self.absorbZoneBgFrame then self.absorbZoneBgFrame:SetShown(shieldsEnabled) end

		local incomingEnabled = db.ShowIncomingHeal ~= false
		if self.incomingHealBar then self.incomingHealBar:SetShown(incomingEnabled) end

		local maxHealth = UnitHealthMax(self.unit) or 0
		local totalAbsorbs = UnitGetTotalAbsorbs(self.unit) or 0

		self.overshieldBar:SetMinMaxValues(0, maxHealth)

		if self.regularAbsorbBar then
			if self.healPredictionCalc and UnitGetDetailedHealPrediction then
				-- Midnight+: use calculator to avoid secret value arithmetic
				UnitGetDetailedHealPrediction(self.unit, nil, self.healPredictionCalc)
				local absorbAmount, clamped = self.healPredictionCalc:GetDamageAbsorbs()
				local missingHealth = self.healPredictionCalc:GetMissingHealth()
				self.regularAbsorbBar:SetMinMaxValues(0, missingHealth)
				self.regularAbsorbBar:SetValue(absorbAmount or 0)
				local overshieldOpacity = (db.Shield and db.Shield.Opacity) or 1
				self.regularAbsorbBar:SetAlphaFromBoolean(clamped, 0, overshieldOpacity)
				if self.absorbZoneBgFrame then self.absorbZoneBgFrame:SetAlphaFromBoolean(clamped, 0, 1) end
				self.overshieldBar:SetValue(totalAbsorbs)
				self.overshieldBar:SetAlphaFromBoolean(clamped, overshieldOpacity, 0)
				if self.incomingHealBar and incomingEnabled then
					local incomingAmount = self.healPredictionCalc:GetIncomingHeals()
					self.incomingHealBar:SetMinMaxValues(0, missingHealth)
					self.incomingHealBar:SetValue(incomingAmount)
				end
			else
				-- Legacy: values are non-secret numbers, direct math is safe
				local hp = UnitHealth(self.unit) or 0
				local remaining = math.max(0, maxHealth - hp)
				local cappedAbsorb = math.min(totalAbsorbs, remaining)
				local hasOvershield = totalAbsorbs > remaining
				self.regularAbsorbBar:SetMinMaxValues(0, remaining)
				self.regularAbsorbBar:SetValue(cappedAbsorb)
				local overshieldOpacity = (db.Shield and db.Shield.Opacity) or 1
				self.regularAbsorbBar:SetAlpha(hasOvershield and 0 or overshieldOpacity)
				if self.absorbZoneBgFrame then self.absorbZoneBgFrame:SetAlpha(hasOvershield and 0 or 1) end
				self.overshieldBar:SetValue(math.max(0, totalAbsorbs - remaining))
				self.overshieldBar:SetAlpha(hasOvershield and overshieldOpacity or 0)
				if self.incomingHealBar and incomingEnabled then
					local incomingHeals = UnitGetIncomingHeals and UnitGetIncomingHeals(self.unit) or 0
					self.incomingHealBar:SetMinMaxValues(0, remaining)
					self.incomingHealBar:SetValue(math.min(incomingHeals, remaining))
				end
			end
		end

		self:UpdateStagger()
	end

	function group:IsStaggerShown()
		return self.staggerBar ~= nil and db.ShowStagger ~= false and IsBrewmaster()
	end

	function group:UpdateStagger()
		if not self.staggerBar then
			return
		end

		local shown = self:IsStaggerShown()

		if shown ~= self.staggerBar:IsShown() then
			self:UpdateSizes()
			self:UpdateVisibility()
		end

		if not shown then
			return
		end

		local stagger = UnitStagger("player") or 0
		local maxHealth = UnitHealthMax("player") or 0

		self.staggerBar:SetMinMaxValues(0, maxHealth)
		self.staggerBar:SetValue(stagger, smoothing)

		if db.ShowText and self.staggerText then
			self.staggerText:SetText(FormatStaggerText(stagger, maxHealth))
		end
	end

	-- Inside and Manual hang from the power bar, so the mana bar hides along with it.
	function group:IsShapeshiftManaShown()
		if not self.shapeshiftManaBar or not db.ShapeshiftMana.Enabled or db.ShowPower == false then
			return false
		end

		local _, token = UnitPowerType(self.unit)

		return token ~= nil and token ~= "MANA"
	end

	function group:UpdateShapeshiftMana()
		if not self:IsShapeshiftManaShown() then
			return
		end

		local mana = UnitPower(self.unit, MANA) or 0
		local max = UnitPowerMax(self.unit, MANA) or 0

		self.shapeshiftManaBar:SetMinMaxValues(0, max)
		self.shapeshiftManaBar:SetValue(mana, smoothing)

		local mode = db.ShapeshiftMana.Text

		if mode == "Value" then
			self.shapeshiftManaText:SetText(FormatPowerValue(mana, max))
		elseif mode == "Percent" then
			self.shapeshiftManaText:SetText(FormatPowerPercent(self.unit, MANA, mana, max))
		end
	end

	function group:UpdateShapeshiftManaColor()
		if not self.shapeshiftManaBar then
			return
		end

		local color = PowerBarColor and PowerBarColor["MANA"]

		if color and color.r and color.g and color.b then
			SetBarColor(self.shapeshiftManaBar, color.r, color.g, color.b)
		else
			SetBarColor(self.shapeshiftManaBar, 0, 0, 1)
		end
	end

	function group:UpdatePowerCost()
		local bar = self.powerCostBar

		if not bar then return end

		local cost = db.PowerCost.Enabled and self.castSpellID and ReadCastCost(self.castSpellID, self.powerType)

		if cost == nil or cost == false then
			bar:Hide()
			return
		end

		bar:SetMinMaxValues(0, UnitPower(self.unit, self.powerType) or 0)
		bar:SetValue(cost)
		bar:Show()
	end

	function group:OnCastStart(castGUID, spellID)
		if not self.powerCostBar then return end

		self.castGUID = castGUID
		self.castSpellID = spellID
		self:UpdatePowerCost()
	end

	function group:OnCastEnd(castGUID)
		-- A late end event from the previous cast must not clear a queued cast that has started.
		if not mini:IsSecret(castGUID) and castGUID ~= self.castGUID then return end

		self:ClearCast()
	end

	function group:ClearCast()
		self.castGUID = nil
		self.castSpellID = nil
		self:UpdatePowerCost()
	end

	function group:UpdatePower()
		if not self.powerBar then return end

		local powerType = UnitPowerType(self.unit)
		self.powerType = powerType
		local power = UnitPower(self.unit, powerType) or 0
		local max = UnitPowerMax(self.unit, powerType) or 1

		self.powerBar:SetMinMaxValues(0, max)
		self.powerBar:SetValue(power, smoothing)

		local r, g, b = GetPowerColor()
		SetBarColor(self.powerBar, r, g, b)

		if db.ShowText and self.powerText then
			if db.UsePercent then
				self.powerText:SetText(FormatPowerPercent(self.unit, powerType, power, max))
			else
				self.powerText:SetText(FormatPowerValue(power, max))
			end
		end

		self:UpdatePowerCost()
	end

	function group:CreateClassPower()
		self.classPowerRow = CreateFrame("Frame", nil, self.container)
		self.classPowerRow:SetFrameLevel((self.container:GetFrameLevel() or 0) + 1)
		self.classPowerBoxes = {}
	end

	---Creates box i the first time it's needed, so the pool only ever grows to the largest
	---max this character has shown.
	function group:GetClassPowerBox(index)
		local box = self.classPowerBoxes[index]

		if box then
			return box
		end

		box = CreateFrame("StatusBar", nil, self.classPowerRow)
		box:SetFrameLevel((self.classPowerRow:GetFrameLevel() or 0) + 1)
		box.Background = CreateBackground(box)
		box.Background:SetTexture(GetConfiguredTexture())
		box:SetStatusBarTexture(GetConfiguredTexture())

		local texture = box:GetStatusBarTexture()
		if texture then
			texture:SetHorizTile(false)
			texture:SetVertTile(false)
		end

		CreateBorder(box)
		ApplyBorder(box)

		self.classPowerBoxes[index] = box

		return box
	end

	---The last box is also anchored to the row's right edge so rounding never leaves a ragged end.
	function group:LayoutClassPowerBoxes(n)
		local spacing = (db.ClassPower.Spacing or 0) + GetBorderGapExtra()
		local rowWidth = db.Width or 150
		local boxWidth = math.max(1, math.floor((rowWidth - (n - 1) * spacing) / n))

		for i = 1, n do
			local box = self:GetClassPowerBox(i)
			box:ClearAllPoints()
			box:SetHeight(db.ClassPower.Height or 10)

			if i == 1 then
				box:SetPoint("LEFT", self.classPowerRow, "LEFT", 0, 0)
			else
				box:SetPoint("LEFT", self.classPowerBoxes[i - 1], "RIGHT", spacing, 0)
			end

			if i == n then
				box:SetPoint("RIGHT", self.classPowerRow, "RIGHT", 0, 0)
			else
				box:SetWidth(boxWidth)
			end

			box:Show()
		end

		for i = n + 1, #self.classPowerBoxes do
			self.classPowerBoxes[i]:Hide()
		end
	end

	---Skipped when n hasn't moved since the last call, since this runs on every power tick.
	function group:LayoutClassPowerBoxesIfNeeded(n)
		if self.classPowerLayoutN == n then
			return
		end

		self:LayoutClassPowerBoxes(n)
		self.classPowerLayoutN = n
	end

	function group:UpdateClassPowerBoxesForPower(info)
		local current, max, mod = addon.ClassPower:ReadPower(info)
		local r, g, b = GetClassPowerColor(info.Token, info.PowerType)

		-- A secret max can't be divided into pips, so it's shown as a single bar spanning the
		-- row instead.
		if mini:IsSecret(max) then
			self:LayoutClassPowerBoxesIfNeeded(1)

			local box = self.classPowerBoxes[1]
			box:SetMinMaxValues(0, max)
			box:SetValue(current)
			SetBarColor(box, r, g, b)

			return
		end

		local n = max
		if type(n) ~= "number" or n < 1 then
			n = 1
		end

		self:LayoutClassPowerBoxesIfNeeded(n)

		for i = 1, n do
			local box = self.classPowerBoxes[i]
			box:SetMinMaxValues((i - 1) * mod, i * mod)
			box:SetValue(current)
			SetBarColor(box, r, g, b)
		end
	end

	---Only runs while a rune is recharging.
	function group:SetRuneUpdateEnabled(enabled)
		if enabled == self.runeUpdateEnabled then
			return
		end

		self.runeUpdateEnabled = enabled

		if enabled then
			self.runeUpdateElapsed = 0

			self.classPowerRow:SetScript("OnUpdate", function(_, elapsed)
				self.runeUpdateElapsed = self.runeUpdateElapsed + elapsed

				if self.runeUpdateElapsed < RUNE_UPDATE_INTERVAL then
					return
				end

				self.runeUpdateElapsed = 0
				self:UpdateClassPowerRunes()
			end)
		else
			self.classPowerRow:SetScript("OnUpdate", nil)
		end
	end

	function group:UpdateClassPowerRunes()
		self:LayoutClassPowerBoxesIfNeeded(6)

		local now = GetTime()

		-- Reused across calls because this runs ten times a second.
		if not self.runeStates then
			self.runeStates = {}
		end

		local runes = self.runeStates

		for i = 1, 6 do
			local start, duration, ready, runeType = addon.ClassPower:ReadRune(i)
			local state = runes[i]

			if not state then
				state = {}
				runes[i] = state
			end

			state.Ready = ready or not duration or duration <= 0
			state.Start = start
			state.Duration = duration
			state.Type = runeType
			state.Remaining = state.Ready and 0 or math.max(0, (start + duration) - now)
		end

		-- Mainline reads like Blizzard's own rune bar: ready runes first, then soonest ready.
		-- Classic pairs are positional, so their order is left alone.
		if WOW_PROJECT_ID == WOW_PROJECT_MAINLINE then
			table.sort(runes, CompareRuneReadiness)
		end

		local anyRecharging = false
		local specId = WOW_PROJECT_ID == WOW_PROJECT_MAINLINE and addon.ClassPower:CurrentSpecId() or nil

		for slot = 1, 6 do
			local rune = runes[slot]
			local box = self.classPowerBoxes[slot]
			local r, g, b = GetRuneColor(rune.Type, specId)

			if rune.Ready then
				box:SetMinMaxValues(0, 1)
				box:SetValue(1)
			else
				box:SetMinMaxValues(0, rune.Duration)
				box:SetValue(now - rune.Start)
				anyRecharging = true
			end

			SetBarColor(box, r, g, b)
		end

		self:SetRuneUpdateEnabled(anyRecharging)
	end

	function group:UpdateClassPower()
		if not self.classPowerRow then
			return
		end

		local info = ResolveClassPower()
		local wasShown = self.classPowerRow:IsShown()

		-- Cached so UNIT_POWER_UPDATE/FREQUENT can filter its own token without resolving again
		-- on every tick. Runes refresh from RUNE_POWER_UPDATE/RUNE_TYPE_UPDATE instead.
		self.classPowerToken = info and info.Kind ~= "Runes" and info.Token or nil

		self.classPowerRow:SetShown(info ~= nil)

		if not info then
			self:SetRuneUpdateEnabled(false)
		elseif info.Kind == "Runes" then
			self:UpdateClassPowerRunes()
		else
			self:SetRuneUpdateEnabled(false)
			self:UpdateClassPowerBoxesForPower(info)
		end

		-- Row height doesn't depend on n, so only a shown-state change needs a resize.
		if (info ~= nil) ~= wasShown then
			self:UpdateSizes()
			self:UpdateVisibility()
		end
	end

	-- Renders the server's power regen tick. Classic-only: retail regen is continuous, so
	-- these frames are never created there and the option never appears.
	function group:CreateTicker()
		-- Parented to the power bar so it inherits its visibility, and one level above it so
		-- the marker draws over the fill but stays under the text frame.
		self.tickFrame = CreateFrame("Frame", nil, self.powerBar)
		self.tickFrame:SetAllPoints(self.powerBar)
		-- Above the cost overlay and the shapeshift mana bar, which sit one and two levels over the bar.
		self.tickFrame:SetFrameLevel((self.powerBar:GetFrameLevel() or 0) + 3)
		self.tickFrame:Hide()

		-- Deliberately a flat, fully opaque block with no edging. The marker sweeps across both
		-- the filled bar and the dark empty part behind it, and anything that lets the
		-- background through - translucency, or an edge colour that only contrasts with one of
		-- them - makes it look like it changes as it crosses over. Legibility comes from the
		-- colour instead, which is why the default contrasts with both.
		self.tickSpark = self.tickFrame:CreateTexture(nil, "OVERLAY")
		self.tickSpark:Hide()

		-- Hiding the host frame stops the OnUpdate, so a disabled ticker - or a faded out
		-- bar group - costs nothing per frame.
		self.tickFrame:SetScript("OnUpdate", function()
			self:UpdateTicker()
		end)
	end

	function group:UpdateTicker()
		if not self.tickFrame then
			return
		end

		local ticker = db.Ticker
		local progress = addon.PowerTick:GetProgress()

		if not progress then
			-- Full power, a power type that doesn't tick, or the cadence isn't known yet -
			-- which covers the five second rule, since nothing arrives during it anyway.
			self.tickSpark:Hide()
			return
		end

		local color = ticker.Color
		local r = (color and color[1]) or 1
		local g = (color and color[2]) or 1
		local b = (color and color[3]) or 1
		local alpha = ticker.Opacity or 1

		-- This runs every frame the marker is visible, and SetColorTexture rebuilds the
		-- texture, so only write it when the configured colour has actually moved.
		if
			self.tickSparkR ~= r
			or self.tickSparkG ~= g
			or self.tickSparkB ~= b
			or self.tickSparkA ~= alpha
		then
			self.tickSparkR, self.tickSparkG, self.tickSparkB, self.tickSparkA = r, g, b, alpha
			self.tickSpark:SetColorTexture(r, g, b, alpha)
		end

		local width = self.tickFrame:GetWidth() or 0
		local thickness = ticker.Thickness or 2
		-- Centred on the boundary, then held inside the bar so it doesn't hang off either end.
		local offset = mini:ClampFloat(progress * width - thickness / 2, 0, math.max(0, width - thickness), 0)

		self.tickSpark:SetWidth(thickness)
		self.tickSpark:SetPoint("TOPLEFT", self.tickFrame, "TOPLEFT", offset, 0)
		self.tickSpark:SetPoint("BOTTOMLEFT", self.tickFrame, "BOTTOMLEFT", offset, 0)
		self.tickSpark:Show()
	end

	function group:UpdateTickerVisibility()
		if not self.tickFrame then
			return
		end

		local ticker = db.Ticker
		local enabled = (ticker and ticker.Enabled and db.ShowPower ~= false) and true or false

		-- The detector polls independently of this frame: it has to keep tracking the cadence
		-- while the marker is hidden, which it is at full power and through the five second rule.
		addon.PowerTick:SetEnabled(enabled)
		self.tickFrame:SetShown(enabled)

		if enabled then
			self:UpdateTicker()
		end
	end

	function group:UpdatePowerCostColor()
		if not self.powerCostBar then return end

		local pc = db.PowerCost.Color
		self.powerCostBar:SetStatusBarColor(
			(pc and pc[1]) or 0,
			(pc and pc[2]) or 1,
			(pc and pc[3]) or 1,
			db.PowerCost.Opacity or 0.6
		)
	end

	function group:UpdateColors()
		local hr, hg, hb

		if db.UseClassColorHealth then
			hr, hg, hb = GetClassColor(self.unit)
		end

		if not hr then
			hr = (db.HealthColor and db.HealthColor[1]) or 0
			hg = (db.HealthColor and db.HealthColor[2]) or 1
			hb = (db.HealthColor and db.HealthColor[3]) or 0
		end

		SetBarColor(self.healthBar, hr, hg, hb)

		if self.absorbZoneBg then
			self.absorbZoneBg:SetVertexColor(hr, hg, hb, 1)
		end

		local oc = db.Shield and db.Shield.Color
		local ocr = (oc and oc[1]) or 1
		local ocg = (oc and oc[2]) or 1
		local ocb = (oc and oc[3]) or 1

		if self.regularAbsorbBar then
			self.regularAbsorbBar:SetStatusBarColor(ocr, ocg, ocb, 1)
			if self.regularAbsorbBar.Background then
				self.regularAbsorbBar.Background:SetVertexColor(ocr, ocg, ocb, 1)
			end
		end

		if self.overshieldBar then
			self.overshieldBar:SetStatusBarColor(ocr, ocg, ocb, 1)
			if self.overshieldBar.Background then
				self.overshieldBar.Background:SetVertexColor(ocr, ocg, ocb, 1)
			end
		end

		if self.incomingHealBar then
			local ihc = db.IncomingHealColor
			self.incomingHealBar:SetStatusBarColor(
				(ihc and ihc[1]) or 0,
				(ihc and ihc[2]) or 1,
				(ihc and ihc[3]) or 0,
				1
			)
		end

		self:UpdatePowerCostColor()
		self:UpdateShapeshiftManaColor()

		if self.staggerBar then
			local sc = db.StaggerColor
			SetBarColor(self.staggerBar, (sc and sc[1]) or 1, (sc and sc[2]) or 0.98, (sc and sc[3]) or 0.72)
		end

		if self.powerBar then
			local r, g, b = GetPowerColor()
			SetBarColor(self.powerBar, r, g, b)
		end
	end

	function group:UpdateTextures()
		local texture = GetConfiguredTexture()

		self.healthBar:SetStatusBarTexture(texture)

		local hpTexture = self.healthBar:GetStatusBarTexture()

		if hpTexture == nil then
			self.healthBar:SetStatusBarTexture(fallbackTexture)
			hpTexture = self.healthBar:GetStatusBarTexture()
		end

		if hpTexture then
			hpTexture:SetHorizTile(false)
			hpTexture:SetVertTile(false)
		end

		if texture and self.healthBar.Background then
			self.healthBar.Background:SetTexture(texture)
		end

		if self.powerBar then
			self.powerBar:SetStatusBarTexture(texture)
			local powerTexture = self.powerBar:GetStatusBarTexture()

			if powerTexture == nil then
				self.powerBar:SetStatusBarTexture(fallbackTexture)
				powerTexture = self.powerBar:GetStatusBarTexture()
			end

			if powerTexture then
				powerTexture:SetHorizTile(false)
				powerTexture:SetVertTile(false)
			end

			if texture and self.powerBar.Background then
				self.powerBar.Background:SetTexture(texture)
			end
		end

		if texture and self.incomingHealBar then
			self.incomingHealBar:SetStatusBarTexture(texture)
			local ihTex = self.incomingHealBar:GetStatusBarTexture()
			if ihTex then
				ihTex:SetHorizTile(false)
				ihTex:SetVertTile(false)
			end
		end

		if texture and self.powerCostBar then
			self.powerCostBar:SetStatusBarTexture(texture)
			local costTex = self.powerCostBar:GetStatusBarTexture()
			if costTex then
				costTex:SetHorizTile(false)
				costTex:SetVertTile(false)
			end

			-- A new texture drops the bar's colour, and UpdateColors runs before the first one.
			self:UpdatePowerCostColor()
		end

		if self.staggerBar then
			self.staggerBar:SetStatusBarTexture(texture)
			local staggerTexture = self.staggerBar:GetStatusBarTexture()

			if staggerTexture == nil then
				self.staggerBar:SetStatusBarTexture(fallbackTexture)
				staggerTexture = self.staggerBar:GetStatusBarTexture()
			end

			if staggerTexture then
				staggerTexture:SetHorizTile(false)
				staggerTexture:SetVertTile(false)
			end

			if texture and self.staggerBar.Background then
				self.staggerBar.Background:SetTexture(texture)
			end
		end

		if self.shapeshiftManaBar then
			self.shapeshiftManaBar:SetStatusBarTexture(texture)
			local manaTexture = self.shapeshiftManaBar:GetStatusBarTexture()

			if manaTexture == nil then
				self.shapeshiftManaBar:SetStatusBarTexture(fallbackTexture)
				manaTexture = self.shapeshiftManaBar:GetStatusBarTexture()
			end

			if manaTexture then
				manaTexture:SetHorizTile(false)
				manaTexture:SetVertTile(false)
			end

			if texture and self.shapeshiftManaBar.Background then
				self.shapeshiftManaBar.Background:SetTexture(texture)
			end

			-- A new texture drops the bar's colour, and UpdateColors runs before the first one.
			self:UpdateShapeshiftManaColor()
		end

		if texture and self.regularAbsorbBar and self.regularAbsorbBar.Background then
			self.regularAbsorbBar.Background:SetTexture(texture)
		end

		if texture and self.overshieldBar and self.overshieldBar.Background then
			self.overshieldBar.Background:SetTexture(texture)
		end

		if texture and self.absorbZoneBg then
			self.absorbZoneBg:SetTexture(texture)
		end

		if self.classPowerBoxes then
			for _, box in ipairs(self.classPowerBoxes) do
				box:SetStatusBarTexture(texture)

				local boxTexture = box:GetStatusBarTexture()

				if boxTexture == nil then
					box:SetStatusBarTexture(fallbackTexture)
					boxTexture = box:GetStatusBarTexture()
				end

				if boxTexture then
					boxTexture:SetHorizTile(false)
					boxTexture:SetVertTile(false)
				end

				if texture and box.Background then
					box.Background:SetTexture(texture)
				end
			end
		end
	end

	function group:UpdateFonts()
		self.healthText:SetFont(db.Font or "Fonts\\FRIZQT__.TTF", db.FontSize or 11, db.FontFlags or "OUTLINE")

		if self.powerText then
			self.powerText:SetFont(db.Font or "Fonts\\FRIZQT__.TTF", db.FontSize or 11, db.FontFlags or "OUTLINE")
		end

		if self.staggerText then
			self.staggerText:SetFont(db.Font or "Fonts\\FRIZQT__.TTF", db.FontSize or 11, db.FontFlags or "OUTLINE")
		end

		if self.shapeshiftManaText then
			local size = mini:ClampInt(db.ShapeshiftMana.FontSize, 8, 24, 10)
			self.shapeshiftManaText:SetFont(db.Font or "Fonts\\FRIZQT__.TTF", size, db.FontFlags or "OUTLINE")
		end
	end

	function group:UpdateVisibility()
		if not self.hasPower then
			if not db.ShowPetBar or not UnitExists("pet") then
				self.container:SetAlpha(0)
				self.container:Hide()
				self.container.IsShowing = false
				return
			end
		end

		if self.rowsEmpty or (db.HideWhenMounted and IsRiding()) then
			self.container:SetAlpha(0)
			self.container:Hide()
			self.container.IsShowing = false
			-- FadeTo compares against this, so a stale value would replay the fade out on a hidden frame.
			self.container.TargetAlpha = 0
			return
		end

		if db.AlwaysShow then
			local inCombat = UnitAffectingCombat("player")
			local targetAlpha = inCombat and 1 or (db.OutOfCombatOpacity or 1)
			self:FadeTo(true, targetAlpha)
			return
		end

		self:FadeTo(UnitAffectingCombat("player"))
	end

	function group:Load()
		self.container = CreateFrame("Frame", containerName, UIParent, "BackdropTemplate")

		mini:MakeMovable(self.container, getPositionDb(), {
			IsLocked = function()
				return getPositionDb().Locked and true or false
			end,
			-- The client picks its own anchor point on drop, so this puts it back on the top edge.
			OnMoved = function()
				self:ApplyPosition(self.layoutHeight)
			end,
		})

		self.container:SetAlpha(0)
		self.container:Hide()

		self:SetupFadeAnimations()

		self.healthBar = CreateFrame("StatusBar", nil, self.container)
		self.healthBar.Background = CreateBackground(self.healthBar)

		-- Created before absorb zone frames so absorb zone renders on top within the same frame level
		self.incomingHealBar = CreateFrame("StatusBar", nil, self.container)
		self.incomingHealBar:SetStatusBarColor(0, 1, 0, 1)

		self.regularAbsorbBar = CreateFrame("StatusBar", nil, self.container)
		self.regularAbsorbBar:SetStatusBarTexture("Interface\\RaidFrame\\Shield-Overlay")

		local regAbsTex = self.regularAbsorbBar:GetStatusBarTexture()
		if regAbsTex then
			regAbsTex:SetTexture("Interface\\RaidFrame\\Shield-Overlay", "REPEAT", "REPEAT")
			regAbsTex:SetHorizTile(true)
			regAbsTex:SetVertTile(true)
			regAbsTex:SetDrawLayer("ARTWORK", 1)
			regAbsTex:SetDesaturated(true)

			-- Background anchored to the fill texture's right so it only covers the absorb region
			self.regularAbsorbBar.Background = self.regularAbsorbBar:CreateTexture(nil, "BACKGROUND")
			self.regularAbsorbBar.Background:SetPoint("TOPLEFT", self.regularAbsorbBar, "TOPLEFT", 0, 0)
			self.regularAbsorbBar.Background:SetPoint("BOTTOMRIGHT", regAbsTex, "BOTTOMRIGHT", 0, 0)

			-- StatusBar wrapper so we can use SetAlphaFromBoolean to hide when an overshield is active
			self.absorbZoneBgFrame = CreateFrame("StatusBar", nil, self.container)
			self.absorbZoneBg = self.absorbZoneBgFrame:CreateTexture(nil, "ARTWORK")
			self.absorbZoneBg:SetPoint("TOPLEFT", self.absorbZoneBgFrame, "TOPLEFT", 0, 0)
			self.absorbZoneBg:SetPoint("BOTTOMRIGHT", regAbsTex, "BOTTOMRIGHT", 0, 0)
		end

		self.regularAbsorbBar:SetStatusBarColor(1, 1, 1, 1)

		self.overshieldBar = CreateFrame("StatusBar", nil, self.container)
		self.overshieldBar:SetAllPoints(self.healthBar)
		self.overshieldBar:SetReverseFill(true)
		self.overshieldBar:SetStatusBarTexture("Interface\\RaidFrame\\Shield-Overlay")

		local absTex = self.overshieldBar:GetStatusBarTexture()
		if absTex then
			absTex:SetTexture("Interface\\RaidFrame\\Shield-Overlay", "REPEAT", "REPEAT")
			absTex:SetHorizTile(true)
			absTex:SetVertTile(true)
			absTex:SetDrawLayer("ARTWORK", 1)
			absTex:SetDesaturated(true)

			-- Background anchored to the fill texture's left so it only covers the overshield region
			self.overshieldBar.Background = self.overshieldBar:CreateTexture(nil, "BACKGROUND")
			self.overshieldBar.Background:SetPoint("TOPRIGHT", self.overshieldBar, "TOPRIGHT", 0, 0)
			self.overshieldBar.Background:SetPoint("BOTTOMLEFT", absTex, "BOTTOMLEFT", 0, 0)
		end

		self.overshieldBar:SetStatusBarColor(1, 1, 1, 1)

		if self.unit == "player" and addon:HasStagger() then
			self.staggerBar = CreateFrame("StatusBar", nil, self.container)
			self.staggerBar.Background = CreateBackground(self.staggerBar)
		end

		-- Tests find the power bar as the last StatusBar on the container, so this goes before it.
		if self.unit == "player" and addon:HasShapeshiftMana() then
			self.shapeshiftManaBar = CreateFrame("StatusBar", nil, self.container)
			self.shapeshiftManaBar.Background = CreateBackground(self.shapeshiftManaBar)
		end

		if self.hasPower then
			self.powerBar = CreateFrame("StatusBar", nil, self.container)
			self.powerBar.Background = CreateBackground(self.powerBar)
			self:CreateClassPower()
		end

		self:UpdateTextures()

		if self.powerBar and GetSpellPowerCost then
			-- The fill's own corner tracks the power with no arithmetic, so a secret value works.
			self.powerCostBar = CreateFrame("StatusBar", nil, self.powerBar)
			self.powerCostBar:SetReverseFill(true)
			self.powerCostBar:SetPoint("TOPLEFT", self.powerBar, "TOPLEFT", 0, 0)
			self.powerCostBar:SetPoint("BOTTOMRIGHT", self.powerBar:GetStatusBarTexture(), "BOTTOMRIGHT", 0, 0)
			self.powerCostBar:Hide()
		end

		-- Anchor bars to the right edge of the health bar fill texture so they auto-track health changes.
		self.incomingHealBar:SetPoint("TOPLEFT", self.healthBar:GetStatusBarTexture(), "TOPRIGHT", 0, 0)
		self.incomingHealBar:SetPoint("BOTTOMRIGHT", self.healthBar, "BOTTOMRIGHT", 0, 0)

		self.regularAbsorbBar:SetPoint("TOPLEFT", self.healthBar:GetStatusBarTexture(), "TOPRIGHT", 0, 0)
		self.regularAbsorbBar:SetPoint("BOTTOMRIGHT", self.healthBar, "BOTTOMRIGHT", 0, 0)

		if self.absorbZoneBgFrame then
			self.absorbZoneBgFrame:SetPoint("TOPLEFT", self.healthBar:GetStatusBarTexture(), "TOPRIGHT", 0, 0)
			self.absorbZoneBgFrame:SetPoint("BOTTOMRIGHT", self.healthBar, "BOTTOMRIGHT", 0, 0)
		end

		if CreateUnitHealPredictionCalculator then
			self.healPredictionCalc = CreateUnitHealPredictionCalculator()
			self.healPredictionCalc:SetDamageAbsorbClampMode(Enum.UnitDamageAbsorbClampMode.MissingHealth)
			if Enum.UnitIncomingHealClampMode then
				self.healPredictionCalc:SetIncomingHealClampMode(Enum.UnitIncomingHealClampMode.MissingHealth)
			end
		end

		local baseLevel = self.container:GetFrameLevel() or 0
		self.healthBar:SetFrameLevel(baseLevel + 1)
		if self.powerBar then self.powerBar:SetFrameLevel(baseLevel + 1) end
		if self.powerCostBar then self.powerCostBar:SetFrameLevel(baseLevel + 2) end
		if self.staggerBar then self.staggerBar:SetFrameLevel(baseLevel + 1) end
		-- Inside draws over the power bar and its cost overlay, and its border stays under the text.
		if self.shapeshiftManaBar then self.shapeshiftManaBar:SetFrameLevel(baseLevel + 3) end
		if self.powerBar and addon.PowerTick:IsSupported() then self:CreateTicker() end
		self.incomingHealBar:SetFrameLevel(baseLevel + 1)
		if self.absorbZoneBgFrame then self.absorbZoneBgFrame:SetFrameLevel(baseLevel + 1) end
		-- Shield bars above so they render on top of the incoming heal bar and absorb zone backing
		self.overshieldBar:SetFrameLevel(baseLevel + 3)
		self.regularAbsorbBar:SetFrameLevel(baseLevel + 3)

		CreateBorder(self.healthBar)
		if self.powerBar then CreateBorder(self.powerBar) end
		if self.staggerBar then CreateBorder(self.staggerBar) end
		if self.shapeshiftManaBar then CreateBorder(self.shapeshiftManaBar) end

		-- Text frame sits above the bars and their borders
		local textFrame = CreateFrame("Frame", nil, self.container)
		textFrame:SetFrameLevel(baseLevel + TEXT_FRAME_LEVEL)

		self.healthText = textFrame:CreateFontString(nil, "OVERLAY")
		self.healthText:SetPoint("CENTER", self.healthBar, "CENTER", 0, 0)

		if self.powerBar then
			self.powerText = textFrame:CreateFontString(nil, "OVERLAY")
			self.powerText:SetPoint("CENTER", self.powerBar, "CENTER", 0, 0)
		end

		if self.staggerBar then
			self.staggerText = textFrame:CreateFontString(nil, "OVERLAY")
			self.staggerText:SetPoint("CENTER", self.staggerBar, "CENTER", 0, 0)
		end

		if self.shapeshiftManaBar then
			self.shapeshiftManaText = textFrame:CreateFontString(nil, "OVERLAY")
			self.shapeshiftManaText:SetPoint("CENTER", self.shapeshiftManaBar, "CENTER", 0, 0)
		end

		self:UpdateFonts()
	end

	function group:UpdateBorders()
		ApplyBorder(self.healthBar)

		if self.powerBar then
			ApplyBorder(self.powerBar)
		end

		if self.staggerBar then
			ApplyBorder(self.staggerBar)
		end

		if self.shapeshiftManaBar then
			ApplyBorder(self.shapeshiftManaBar)
		end

		if self.classPowerBoxes then
			for _, box in ipairs(self.classPowerBoxes) do
				ApplyBorder(box)
			end
		end
	end

	function group:Reload()
		-- A settings change can move Width, Spacing or the class power Height without changing
		-- the box count, so the cache that skips re-layout on an unchanged count can't be trusted here.
		self.classPowerLayoutN = nil

		-- Sized first so the position knows the height it needs to find the top edge.
		self:UpdateSizes()
		self:ApplyPosition()
		self:UpdateColors()
		self:UpdateVisibility()
		self:UpdateHealth()
		self:UpdateAbsorb()
		self:UpdatePower()
		self:UpdateShapeshiftMana()
		self:UpdateClassPower()
		self:UpdateTextures()
		self:UpdateBorders()
		self:UpdateFonts()
	end

	return group
end

local function Load()
	playerGroup = CreateBarGroup("player", addonName .. "Frame", true, function() return db end)
	playerGroup:Load()

	petGroup = CreateBarGroup("pet", addonName .. "PetFrame", false, function() return db.Pet end)
	petGroup:Load()

	addon:Reload()
end

local function UpdateAllVisibility()
	playerGroup:UpdateVisibility()
	petGroup:UpdateVisibility()
end

local function OnEvent(_, event, arg1, arg2, arg3)
	if event == "PLAYER_ENTERING_WORLD" then
		-- A zone change can put an arbitrary gap between the last observed tick and the next,
		-- so the cadence has to restart from scratch.
		addon.PowerTick:Reset()
		playerGroup:ClearCast()
		playerGroup:UpdateHealth()
		playerGroup:UpdateAbsorb()
		playerGroup:UpdatePower()
		playerGroup:UpdateSizes()
		playerGroup:UpdateShapeshiftMana()
		playerGroup:UpdateClassPower()
		playerGroup:UpdateVisibility()
		petGroup:UpdateVisibility()
		petGroup:UpdateHealth()
		petGroup:UpdateAbsorb()
		return
	end

	if event == "UNIT_SPELLCAST_START" then
		if arg1 == "player" then
			playerGroup:OnCastStart(arg2, arg3)
		end
		return
	end

	if event == "UNIT_SPELLCAST_STOP" or event == "UNIT_SPELLCAST_FAILED"
	or event == "UNIT_SPELLCAST_INTERRUPTED" or event == "UNIT_SPELLCAST_SUCCEEDED" then
		if arg1 == "player" then
			playerGroup:OnCastEnd(arg2)
		end
		return
	end

	if event == "PLAYER_REGEN_DISABLED" or event == "PLAYER_REGEN_ENABLED"
	or event == "PLAYER_MOUNT_DISPLAY_CHANGED" then
		UpdateAllVisibility()
		return
	end

	if event == "PLAYER_CONTROL_LOST" or event == "PLAYER_CONTROL_GAINED" then
		UpdateAllVisibility()
		-- UnitOnTaxi can still hold its old answer when these fire.
		C_Timer.After(0.5, UpdateAllVisibility)
		return
	end

	if event == "UNIT_FLAGS" then
		if arg1 == "player" then
			UpdateAllVisibility()
		end
		return
	end

	if event == "UNIT_HEALTH" or event == "UNIT_HEALTH_FREQUENT" then
		if arg1 == "player" then
			playerGroup:UpdateHealth()
		elseif arg1 == "pet" then
			petGroup:UpdateHealth()
		end
		return
	end

	if event == "UNIT_POWER_UPDATE" or event == "UNIT_POWER_FREQUENT" then
		if arg1 == "player" then
			playerGroup:UpdatePower()

			if arg2 == "MANA" then
				playerGroup:UpdateShapeshiftMana()
			end

			if db.ClassPower.Enabled and arg2 == POWER_TOKEN_BY_FIELD[playerGroup.classPowerToken] then
				playerGroup:UpdateClassPower()
			end
		end
		return
	end

	if event == "UNIT_DISPLAYPOWER" then
		if arg1 == "player" then
			playerGroup:UpdatePower()
			playerGroup:UpdateSizes()
			playerGroup:UpdateShapeshiftMana()
			playerGroup:UpdateVisibility()
			playerGroup:UpdateClassPower()
		end
		return
	end

	if event == "UNIT_MAXPOWER" then
		if arg1 == "player" then
			playerGroup:UpdateSizes()
			playerGroup:UpdateShapeshiftMana()
			playerGroup:UpdateVisibility()
			playerGroup:UpdateClassPower()
		end
		return
	end

	if event == "PLAYER_SPECIALIZATION_CHANGED" then
		if arg1 == "player" then
			playerGroup:UpdateSizes()
			playerGroup:UpdateVisibility()
			playerGroup:UpdateClassPower()
			playerGroup:UpdateStagger()
		end
		return
	end

	-- Purifying or a stagger tick changes the amount without always touching health.
	if event == "UNIT_AURA" then
		if arg1 == "player" then
			playerGroup:UpdateStagger()
		end
		return
	end

	if event == "RUNE_POWER_UPDATE" or event == "RUNE_TYPE_UPDATE" then
		playerGroup:UpdateClassPower()
		return
	end

	if event == "PLAYER_TARGET_CHANGED" or event == "UNIT_COMBO_POINTS" then
		playerGroup:UpdateClassPower()
		return
	end

	if event == "UNIT_ABSORB_AMOUNT_CHANGED" or event == "UNIT_HEAL_ABSORB_AMOUNT_CHANGED"
	or event == "UNIT_HEAL_PREDICTION" then
		if arg1 == "player" then
			playerGroup:UpdateAbsorb()
		elseif arg1 == "pet" then
			petGroup:UpdateAbsorb()
		end
		return
	end

	if event == "UNIT_PET" then
		if arg1 == "player" then
			petGroup:UpdateVisibility()
			petGroup:UpdateHealth()
			petGroup:UpdateAbsorb()
		end
		return
	end
end

local function OnAddonLoaded()
	GetSpellPowerCost = (C_Spell and C_Spell.GetSpellPowerCost) or _G.GetSpellPowerCost

	addon.Config:Init()

	db = mini:GetSavedVars()

	EnsureMediaSubscription()

	-- Wait for PLAYER_ENTERING_WORLD so other addons have had time to register
	-- their textures with LSM, then defer one frame tick to catch any that
	-- register during the same event cycle.
	local initFrame = CreateFrame("Frame")
	initFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
	initFrame:SetScript("OnEvent", function(self)
		self:UnregisterAllEvents()
		self:SetScript("OnEvent", nil)

		C_Timer.After(0, function()
			Load()

			eventsFrame = CreateFrame("Frame")
			eventsFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
			eventsFrame:RegisterEvent("PLAYER_REGEN_DISABLED")
			eventsFrame:RegisterEvent("PLAYER_REGEN_ENABLED")
			eventsFrame:RegisterEvent("UNIT_PET")
			eventsFrame:RegisterEvent("PLAYER_CONTROL_LOST")
			eventsFrame:RegisterEvent("PLAYER_CONTROL_GAINED")
			RegisterEventGuarded(eventsFrame, "PLAYER_MOUNT_DISPLAY_CHANGED")

			if eventsFrame.RegisterUnitEvent then
				eventsFrame:RegisterUnitEvent("UNIT_HEALTH", "player", "pet")
				eventsFrame:RegisterUnitEvent("UNIT_POWER_UPDATE", "player")
				eventsFrame:RegisterUnitEvent("UNIT_POWER_FREQUENT", "player")
				eventsFrame:RegisterUnitEvent("UNIT_DISPLAYPOWER", "player")
				eventsFrame:RegisterUnitEvent("UNIT_MAXPOWER", "player")
				eventsFrame:RegisterUnitEvent("UNIT_ABSORB_AMOUNT_CHANGED", "player", "pet")
				eventsFrame:RegisterUnitEvent("UNIT_HEAL_ABSORB_AMOUNT_CHANGED", "player", "pet")
				eventsFrame:RegisterUnitEvent("UNIT_HEAL_PREDICTION", "player", "pet")
				eventsFrame:RegisterUnitEvent("UNIT_FLAGS", "player")
			else
				eventsFrame:RegisterEvent("UNIT_HEALTH")
				eventsFrame:RegisterEvent("UNIT_POWER_UPDATE")
				eventsFrame:RegisterEvent("UNIT_POWER_FREQUENT")
				eventsFrame:RegisterEvent("UNIT_DISPLAYPOWER")
				eventsFrame:RegisterEvent("UNIT_MAXPOWER")
				eventsFrame:RegisterEvent("UNIT_ABSORB_AMOUNT_CHANGED")
				eventsFrame:RegisterEvent("UNIT_HEAL_ABSORB_AMOUNT_CHANGED")
				eventsFrame:RegisterEvent("UNIT_HEAL_PREDICTION")
				eventsFrame:RegisterEvent("UNIT_FLAGS")
			end

			RegisterEventGuarded(eventsFrame, "PLAYER_SPECIALIZATION_CHANGED")

			if addon:HasPowerCostPrediction() then
				for _, castEvent in ipairs(CAST_EVENTS) do
					if eventsFrame.RegisterUnitEvent then
						eventsFrame:RegisterUnitEvent(castEvent, "player")
					else
						eventsFrame:RegisterEvent(castEvent)
					end
				end
			end

			if addon:HasStagger() then
				if eventsFrame.RegisterUnitEvent then
					eventsFrame:RegisterUnitEvent("UNIT_AURA", "player")
				else
					eventsFrame:RegisterEvent("UNIT_AURA")
				end
			end

			RegisterEventGuarded(eventsFrame, "RUNE_POWER_UPDATE")
			RegisterEventGuarded(eventsFrame, "RUNE_TYPE_UPDATE")

			if WOW_PROJECT_ID ~= WOW_PROJECT_MAINLINE then
				eventsFrame:RegisterEvent("PLAYER_TARGET_CHANGED")

				-- Wrath and Cata Classic can still fire this legacy event for a same-target
				-- combo point change, alongside or instead of UNIT_POWER_UPDATE.
				RegisterEventGuarded(eventsFrame, "UNIT_COMBO_POINTS")
			end

			eventsFrame:SetScript("OnEvent", OnEvent)
		end)
	end)
end

function addon:Reload()
	playerGroup:Reload()
	petGroup:Reload()
end

mini:WaitForAddonLoad(OnAddonLoaded)
