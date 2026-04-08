-- Initialize the databases
ThreatLoggerDB = ThreatLoggerDB or {}
ThreatLoggerSettings = ThreatLoggerSettings or { isEnabled = false, logOnlyEncounters = false }

-------------------------------------------------
-- UI Creation
-------------------------------------------------
local uiFrame = CreateFrame("Frame", "ThreatLoggerUI", UIParent, "BasicFrameTemplateWithInset")
uiFrame:SetSize(300, 260) -- Increased height to fit the new button
uiFrame:SetPoint("CENTER")
uiFrame:Hide()

uiFrame.title = uiFrame:CreateFontString(nil, "OVERLAY")
uiFrame.title:SetFontObject("GameFontHighlight")
uiFrame.title:SetPoint("CENTER", uiFrame.TitleBg, "CENTER", 5, 0)
uiFrame.title:SetText("Threat Logger Settings")

-- Enable Checkbox
local enableCheckbox = CreateFrame("CheckButton", nil, uiFrame, "UICheckButtonTemplate")
enableCheckbox:SetPoint("TOPLEFT", 20, -40)
enableCheckbox.text = enableCheckbox:CreateFontString(nil, "OVERLAY", "GameFontNormal")
enableCheckbox.text:SetPoint("LEFT", enableCheckbox, "RIGHT", 5, 0)
enableCheckbox.text:SetText("Enable Threat Logging")

-- Encounters Only Checkbox
local encounterCheckbox = CreateFrame("CheckButton", nil, uiFrame, "UICheckButtonTemplate")
encounterCheckbox:SetPoint("TOPLEFT", 20, -80)
encounterCheckbox.text = encounterCheckbox:CreateFontString(nil, "OVERLAY", "GameFontNormal")
encounterCheckbox.text:SetPoint("LEFT", encounterCheckbox, "RIGHT", 5, 0)
encounterCheckbox.text:SetText("Log Only Boss Encounters")

-- Reload Button (Bottom-most)
local reloadButton = CreateFrame("Button", nil, uiFrame, "UIPanelButtonTemplate")
reloadButton:SetSize(140, 30)
reloadButton:SetPoint("BOTTOM", uiFrame, "BOTTOM", 0, 20)
reloadButton:SetText("/reload")

-- Purge Cache Button (Above Reload Button)
local purgeButton = CreateFrame("Button", nil, uiFrame, "UIPanelButtonTemplate")
purgeButton:SetSize(140, 30)
purgeButton:SetPoint("BOTTOM", reloadButton, "TOP", 0, 10)
purgeButton:SetText("Purge Cache")

-- Reload Info Label (Above Purge Cache Button)
local reloadInfoLabel = uiFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
reloadInfoLabel:SetPoint("BOTTOM", purgeButton, "TOP", 0, 10)
reloadInfoLabel:SetWidth(280)
reloadInfoLabel:SetJustifyH("CENTER")
reloadInfoLabel:SetText("\\reload after Purging Cache.\n\\reload to dump Threat Log to the file.")

-- Click Events
enableCheckbox:SetScript("OnClick", function(self)
    ThreatLoggerSettings.isEnabled = self:GetChecked()
    if ThreatLoggerSettings.isEnabled then
        print("|cFF00FF00Threat Logger:|r Logging ENABLED.")
    else
        print("|cFFFF0000Threat Logger:|r Logging DISABLED.")
    end
end)

encounterCheckbox:SetScript("OnClick", function(self)
    ThreatLoggerSettings.logOnlyEncounters = self:GetChecked()
end)

purgeButton:SetScript("OnClick", function()
    ThreatLoggerDB = {}
    print("|cFF00FFFFThreat Logger:|r Cache purged! All saved threat data has been permanently deleted.")
end)

reloadButton:SetScript("OnClick", function()
    ReloadUI()
end)

-- Make the frame draggable
uiFrame:SetMovable(true)
uiFrame:EnableMouse(true)
uiFrame:RegisterForDrag("LeftButton")
uiFrame:SetScript("OnDragStart", uiFrame.StartMoving)
uiFrame:SetScript("OnDragStop", uiFrame.StopMovingOrSizing)

-------------------------------------------------
-- Slash Command Setup
-------------------------------------------------
SLASH_THREATLOGGER1 = "/threatlogger"
SLASH_THREATLOGGER2 = "/tl"
SlashCmdList["THREATLOGGER"] = function()
    if uiFrame:IsShown() then
        uiFrame:Hide()
    else
        enableCheckbox:SetChecked(ThreatLoggerSettings.isEnabled)
        encounterCheckbox:SetChecked(ThreatLoggerSettings.logOnlyEncounters)
        uiFrame:Show()
    end
end

-------------------------------------------------
-- Core Logging Logic
-------------------------------------------------
local eventFrame = CreateFrame("Frame")
eventFrame:RegisterEvent("PLAYER_REGEN_DISABLED")
eventFrame:RegisterEvent("PLAYER_REGEN_ENABLED")
eventFrame:RegisterEvent("PLAYER_LOGIN")

local logTicker

local function GetGroupUnits()
    local units = {"player"}
    if IsInRaid() then
        for i = 1, GetNumGroupMembers() do table.insert(units, "raid" .. i) end
    elseif IsInGroup() then
        for i = 1, GetNumGroupMembers() - 1 do table.insert(units, "party" .. i) end
    end
    return units
end

local function GetEnemyUnits()
    local enemies = {}
    local seenGUIDs = {}

    local function TryAddUnit(unitId)
        if UnitExists(unitId) and UnitCanAttack("player", unitId) and UnitAffectingCombat(unitId) then
            local guid = UnitGUID(unitId)
            if guid and not seenGUIDs[guid] then
                seenGUIDs[guid] = true
                table.insert(enemies, unitId)
            end
        end
    end

    TryAddUnit("target")
    TryAddUnit("focus")
    for i = 1, 5 do TryAddUnit("boss" .. i) end
    for i = 1, 40 do TryAddUnit("nameplate" .. i) end

    if IsInRaid() then
        for i = 1, GetNumGroupMembers() do TryAddUnit("raid" .. i .. "target") end
    elseif IsInGroup() then
        for i = 1, GetNumGroupMembers() - 1 do TryAddUnit("party" .. i .. "target") end
    end

    return enemies
end

eventFrame:SetScript("OnEvent", function(self, event)
    if event == "PLAYER_LOGIN" then
        if type(ThreatLoggerSettings.isEnabled) ~= "boolean" then ThreatLoggerSettings.isEnabled = false end
        if type(ThreatLoggerSettings.logOnlyEncounters) ~= "boolean" then ThreatLoggerSettings.logOnlyEncounters = false end
        
    elseif event == "PLAYER_REGEN_DISABLED" then
        if not ThreatLoggerSettings.isEnabled then return end
        
        logTicker = C_Timer.NewTicker(1, function()
            if not ThreatLoggerSettings.isEnabled then return end 
            if ThreatLoggerSettings.logOnlyEncounters and not IsEncounterInProgress() then return end
            
            local groupUnits = GetGroupUnits()
            local enemyUnits = GetEnemyUnits()
            
            local currentTickData = {
                timestamp = date("%H:%M:%S"),
                enemies = {}
            }
            
            for _, enemyUnit in ipairs(enemyUnits) do
                local enemyData = {
                    mobName = UnitName(enemyUnit),
                    mobGUID = UnitGUID(enemyUnit),
                    threatTable = {}
                }
                
                for _, groupUnit in ipairs(groupUnits) do
                    if UnitExists(groupUnit) then
                        local _, _, _, _, threatvalue = UnitDetailedThreatSituation(groupUnit, enemyUnit)
                        if threatvalue and threatvalue > 0 then
                            local _, englishClass = UnitClass(groupUnit)
                            
                            table.insert(enemyData.threatTable, {
                                name = UnitName(groupUnit),
                                class = englishClass, 
                                threat = threatvalue
                            })
                        end
                    end
                end
                
                if #enemyData.threatTable > 0 then
                    table.insert(currentTickData.enemies, enemyData)
                end
            end
            
            if #currentTickData.enemies > 0 then
                table.insert(ThreatLoggerDB, currentTickData)
            end
        end)
        
    elseif event == "PLAYER_REGEN_ENABLED" then
        if logTicker then
            logTicker:Cancel()
            logTicker = nil
        end
    end
end)