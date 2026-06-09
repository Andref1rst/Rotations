local private = ni.utils.require("private")

-- Кэширование функций
local GetTime, UnitAffectingCombat, UnitCanAttack = GetTime, UnitAffectingCombat, UnitCanAttack
local ipairs, table_wipe = ipairs, table.wipe

-- Таймер последнего каста (для задержек)
local lastCastTime = 0
local CAST_DELAY = 0.5  -- Минимальная задержка между кастами с GCD
local INSTANT_DELAY = 0.1  -- Минимальная задержка между инстантными кастами

-- Быстрые lookup таблицы
local BLACKLISTED_DEBUFFS = {
    [18647] = true,
    ["Гнев деревьев"] = true, ["Спячка"] = true, ["Смерч"] = true,
    ["Замораживающая ловушка"] = true, ["Покаяние"] = true,
    ["Изгнание зла"] = true, ["Сковывание нежити"] = true,
    ["Ошеломление"] = true, ["Парализующий удар"] = true,
    ["Ослепление"] = true, ["Изгнание"] = true,
    ["Порабощение демона"] = true
}

local BLACKLISTED_MONSTERS = {
    [36619]=true, [21508]=true, [19920]=true, [38712]=true, [37007]=true,
    [36954]=true, [19221]=true, [20869]=true, [16809]=true, [20481]=true,
    [36633]=true, [37863]=true, [34800]=true, [100509]=true, [17990]=true,
    [20189]=true, [34605]=true, [34650]=true, [12380]=true, [7370]=true,
    [11262]=true, [36566]=true, [34813]=true, [35265]=true, [38454]=true,
    [24858]=true, [18431]=true, [17096]=true, [16544]=true, [36980]=true,
    [37799]=true, [17167]=true, [33488]=true
}

-- Функция для проверки, можно ли кастовать (добавляет задержку)
local function CanCast(instant)
    local currentTime = GetTime()
    if instant then
        return currentTime - lastCastTime >= INSTANT_DELAY
    else
        return currentTime - lastCastTime >= CAST_DELAY
    end
end

-- Функция для обновления времени каста
local function UpdateCastTime()
    lastCastTime = GetTime()
end

local function IsMonsterBlacklisted(unit)
    return not BLACKLISTED_MONSTERS[ni.unit.id(unit)]
end

local function HasBlacklistedDebuff(unit)
    for debuff in pairs(BLACKLISTED_DEBUFFS) do
        if ni.unit.debuff(unit, debuff) then
            return false
        end
    end
    return true
end

-- GUI (остается без изменений)
local Main_gui = {
    settingsfile = "DDds_opt.json",
    
    -- Заголовок
    {
        type = "title",
        text = "|cffC41E3ADD DK - mod.1|r",
    },
    { type = "separator" },
    {
        type = "entry",
        text = "|cffC41E3AСмена стоек|r",
        enabled = false,
        key = "stances_gui"
    },
    {
        type = "entry",
        text = "|cffC41E3AЛедяные оковы|r",
        enabled = false,
        key = "gui_Chains_of_Ice"
    },
    {
        type = "entry",
        text = "|cffC41E3AРежим соло цели|r",
        enabled = false,
        key = "gui_Single_Target"
    },
    {
        type = "entry",
        text = "|cffC41E3AСейвы|r",
        enabled = false,
        key = "gui_Saves"
    },
    {
        type = "entry",
        text = "|cffC41E3AТринкеты|r",
        enabled = false,
        key = "gui_Trinkets"
    },
    {
        type = "entry",
        text = "|cffC41E3AКик|r",
        enabled = false,
        key = "kick_gui"
    },
    {
        type = "entry",
        text = "|cff8B0000Отладочный лог|r",
        enabled = false,
        key = "debug_gui"
    },
}

local function GetSetting(name)
    for _, v in ipairs(Main_gui) do
        if v.key == name and v.type == "entry" then
            return v.value, v.enabled
        end
    end
end

local function gui_load()
    ni.GUI.AddFrame("DD_menu_frame2", Main_gui)
end

local function gui_unload()
    ni.GUI.DestroyFrame("DD_menu_frame2")
end

-- Черный список дебаффов (без изменений)
local DONT_DISPEL = {
    [305347]=true, [38791]=true, [30128]=true, [28169]=true, [38806]=true,
    [70964]=true, [31803]=true, [60814]=true, [68786]=true, [34916]=true,
    [34917]=true, [34919]=true, [48159]=true, [48160]=true, [30404]=true,
    [30405]=true, [31117]=true, [34438]=true, [35183]=true, [43522]=true,
    [47841]=true, [47843]=true, [65812]=true, [68154]=true, [68155]=true,
    [68156]=true, [44461]=true, [55359]=true, [55360]=true, [55361]=true,
    [55362]=true, [61429]=true, [30108]=true, [34914]=true, [74562]=true,
    [74792]=true, [70867]=true, [70338]=true, [70405]=true
}

for spellId in pairs(DONT_DISPEL) do
    ni.healing.debufftoblacklist(spellId)
end

-- Таймеры
local LastTaunt, AntiTime, LastRase, LastPact, LastReset = 0, 0, 0, 0, 0

-- Данные NPC (без изменений)
local NPC_CASTS = {
    ["Чародейский залп"] = true,
    ["Огненный ливень"] = true,
    ["Исцеление"] = true,
    ["Страх"] = true,
    ["Глубинный ужас"] = true,
    ["Солнечное горение"] = true,
    ["Темное восстановление"] = true,
    ["Грузный топот"] = true
}

local BAD_BUFFS = {
    [9438]=true, [30940]=true, [62532]=true, [59301]=true, [18647]=true,
    [62519]=true, ["Изгнание"] = true,  [33786]=true,
    ["Божественный щит"] = true, ["Длань защиты"] = true
}

-- Кэш врагов (без изменений)
local HighRangeEnemies, AgressiveEnemies = {}, {}
local last_enemies_update = 0
local ENEMIES_UPDATE_INTERVAL = 0.2

local function UpdateEnemies()
    local current_time = GetTime()
    if current_time - last_enemies_update <= ENEMIES_UPDATE_INTERVAL then
        return
    end
    
    table_wipe(HighRangeEnemies)
    table_wipe(AgressiveEnemies)
    
    local temp_enemies = ni.player.enemiesinrange(30)
    for i = 1, #temp_enemies do
        local enemy = temp_enemies[i]
        if ni.player.threat(enemy.guid) ~= -1 then
            HighRangeEnemies[#HighRangeEnemies + 1] = enemy
        end
    end
    
    local temp_close = ni.player.enemiesinrange(5)
    for i = 1, #temp_close do
        local enemy = temp_close[i]
        if ni.player.threat(enemy.guid) ~= -1 then
            AgressiveEnemies[#AgressiveEnemies + 1] = enemy
        end
    end
    
    last_enemies_update = current_time
end

local function HasBadBuff(unit)
    for buff in pairs(BAD_BUFFS) do
        if ni.unit.buff(unit, buff) or ni.unit.debuff(unit, buff) then
            return true
        end
    end
    return false
end

-- Оптимизированные функции проверок (без изменений)
local function ShouldPause()
    local framerate = GetFramerate()
    return IsMounted()
        or UnitInVehicle("player")
        or ni.player.buff(GetSpellInfo(430))
        or ni.player.buff(GetSpellInfo(433))
        or ni.player.debuff(52509)
        or ni.player.isconfused()
        or ni.player.isstunned()
        or ni.player.islooting()
        or UnitIsDeadOrGhost("player")
        or UnitIsAFK("player")
        or framerate < 15
end

local function ShouldCombatPause()
    return IsLeftShiftKeyDown()
        or IsLeftControlKeyDown()
        or IsLeftAltKeyDown()
        or ni.player.iscasting()
        or ni.player.ischanneling()
        or ni.player.isfleeing()
        or HasBadBuff("target")
        or (ni.unit.hp("target") == 100 and UnitInRaid("player"))
end

-- Расписание (без изменений)
local schedule = {
    "Cache",
    "Stances",
    "Pause",
    "Power",
    "Green Shield",
    "Trinkets",
    "Auto Saves",
    "Horn of Winter",
    "Mind Freeze",
    "Strangulation",
    "Healthstone",
    "Combat Pause",
    "Dark Command",
    "Targeting",
    "Attacking",
    "Empower Rune Weapon",
    "Blood Tap",
    "Weapon_dance",
    "Hysteria",
    "Rase",
    "Death Strike for heal",
    "Death and Decay",
    "Pestilence (AOE)",
    "Pestilence (debuff)",
    "Reaping",
    --"Heart Strike with empower",
    "Heart Strike",
    "Blood Boil",
    "Icy Touch",
    "Plague Strike",
    "Death Strike",
}

local functions = {
    ["Cache"] = function()
        if GetTime() - LastReset >= 15 then
            table_wipe(HighRangeEnemies)
            table_wipe(AgressiveEnemies)
            LastReset = GetTime()
        end
        
        if GetTime() - AntiTime > 30 then
            ni.utils.resetlasthardwareaction()
            AntiTime = GetTime()
        end
        
        UpdateEnemies()
    end,
    
    ["Pause"] = function()
        if ShouldPause() then
            return true
        end
        ni.vars.debug = select(2, GetSetting("debug_gui"))
    end,
    
    ["Healthstone"] = function()
        local hstones = {36892, 36893, 36894}
        
        for _, stoneId in ipairs(hstones) do
            if UnitAffectingCombat("player")
            and ni.player.hp() <= 30
            and ni.player.hasitem(stoneId)
            and ni.player.itemcd(stoneId) == 0 then
                return ni.player.useitem(stoneId)
            end
        end
    end,
    
    ["Combat Pause"] = function()
        if ShouldCombatPause() then
            return true
        end
        
        if ni.unit.exists("target")
        and (not ni.player.inmelee("target") or HasBadBuff("target") or not ni.player.isfacing("target"))
        and UnitCanAttack("player", "target")
        and IsCurrentSpell(private.skills.meleeattack) then
            return ni.player.runtext("/stopattack")
        end
    end,
    
    ["Targeting"] = function()
        if UnitAffectingCombat("player")
        and (not ni.unit.exists("target")
            or (ni.unit.exists("target") and not UnitCanAttack("player", "target"))
            or UnitIsDeadOrGhost("target"))
        and #AgressiveEnemies >= 1 then
            return ni.player.runtext("/targetenemy")
        end
    end,
    
    ["Attacking"] = function()
        if ni.player.canattack_m("target")
        and not IsCurrentSpell(private.skills.meleeattack) then
            return ni.spell.cast(private.skills.meleeattack)
        end
    end,
    
    ["Stances"] = function()
        local _, stances_is_on = GetSetting("stances_gui")
        
        if not stances_is_on or ni.player.buff(private.buffs.dk.Frost_Power) or UnitIsDeadOrGhost("player") then
            return false
        end
        
        if ni.spell.cd(private.skills.dk.Empower_Rune_Weapon) == 0
        and ni.spell.available(private.buffs.dk.Unholy_Power, false)
        and not ni.player.buff(private.buffs.dk.Unholy_Power)
        and CanCast(false) then
            UpdateCastTime()
            return ni.spell.cast(private.buffs.dk.Unholy_Power)
        end
        
        if ni.spell.cd(private.skills.dk.Empower_Rune_Weapon) ~= 0
        and ni.spell.cd(private.skills.dk.Empower_Rune_Weapon) < 293
        and ni.spell.available(private.buffs.dk.Blood_Power, false)
        and not ni.player.buff(private.buffs.dk.Blood_Power)
        and CanCast(false) then
            UpdateCastTime()
            return ni.spell.cast(private.buffs.dk.Blood_Power)
        end
    end,
    
    ["Icy Touch"] = function()
        local _, ChainsOfIceIsOn = GetSetting("gui_Chains_of_Ice")
        
        if not ChainsOfIceIsOn
        and not ni.player.issilenced()
        and ni.spell.available(private.skills.dk.Icy_Touch, false)
        and ni.spell.valid("target", private.skills.dk.Icy_Touch, true)
        and ni.unit.debuffremaining("target", private.skills.dk.Frost_Fever, "player") < 3
        and CanCast(false) then
            UpdateCastTime()
            return ni.spell.cast(private.skills.dk.Icy_Touch)
        end
        
        if ChainsOfIceIsOn
        and not ni.player.issilenced()
        and ni.spell.available(private.skills.dk.Chains_of_Ice, false)
        and ni.spell.valid("target", private.skills.dk.Chains_of_Ice, true)
        and not ni.unit.debuff("target", private.skills.dk.Chains_of_Ice, "player")
        and CanCast(false) then
            UpdateCastTime()
            return ni.spell.cast(private.skills.dk.Chains_of_Ice)
        end
    end,
    
    ["Plague Strike"] = function()
        local _, UnholyRune = ni.rune.unholyrunecd()
        
        if not ni.player.isdisarmed()
        and ni.spell.available(private.skills.dk.Plague_Strike, false)
        and ni.player.canattack_m("target")
        and (ni.unit.debuffremaining("target", private.skills.dk.Blood_Plague, "player") < 3
            or (ni.rune.available() == 1 and UnholyRune >= 1))
        and CanCast(false) then
            UpdateCastTime()
            return ni.spell.cast(private.skills.dk.Plague_Strike)
        end
    end,
    
    ["Heart Strike with empower"] = function()
        if not ni.player.isdisarmed()
        and ni.spell.available(private.skills.dk.Heart_Strike, false)
        and ni.player.canattack_m("target")
        and ni.unit.debuff("target", private.skills.dk.Frost_Fever, "player")
        and ni.unit.debuff("target", private.skills.dk.Blood_Plague, "player")
        and ni.player.buffstacks(private.skills.dk.Heart_Strike_Empower) == 3
        and CanCast(false) then
            UpdateCastTime()
            return ni.spell.cast(private.skills.dk.Heart_Strike)
        end
    end,

    ["Heart Strike"] = function()
        local _, singleTargetMode = GetSetting("gui_Single_Target")
        if not ni.player.isdisarmed()
        and ni.spell.available(private.skills.dk.Heart_Strike)
        and IsUsableSpell(private.skills.dk.Heart_Strike)
        and ni.player.canattack_m("target")
        and ni.unit.debuff("target", private.skills.dk.Frost_Fever, "player")
        and ni.unit.debuff("target", private.skills.dk.Blood_Plague, "player")
        and CanCast(false) then
            if not singleTargetMode then
                if #AgressiveEnemies < 3 or ni.player.buffstacks(private.skills.dk.Heart_Strike_Empower) == 3 then
                    UpdateCastTime()
                    return ni.spell.cast(private.skills.dk.Heart_Strike)
                end
            end
            if singleTargetMode then
                UpdateCastTime()
                return ni.spell.cast(private.skills.dk.Blood_Strike)
            end
        end
    end,
    
    ["Death Strike for heal"] = function()
        if (ni.player.hp() < 50
            or ni.player.buff(private.skills.dk.Vampiric_Blood)
            or ni.player.buff(private.skills.dk.Icebound_Fortitude))
        and ni.spell.available(private.skills.dk.Death_Strike, false)
        and ni.player.canattack_m("target")
        and ni.unit.debuff("target", private.skills.dk.Frost_Fever, "player")
        and ni.unit.debuff("target", private.skills.dk.Blood_Plague, "player")
        and CanCast(false) then
            UpdateCastTime()
            return ni.spell.cast(private.skills.dk.Death_Strike)
        end
    end,
    
    ["Death Strike"] = function()
        if not ni.player.isdisarmed()
        and ni.spell.available(private.skills.dk.Death_Strike, false)
        and ni.player.canattack_m("target")
        and ni.unit.debuff("target", private.skills.dk.Frost_Fever, "player")
        and ni.unit.debuff("target", private.skills.dk.Blood_Plague, "player")
        and CanCast(false) then
            UpdateCastTime()
            return ni.spell.cast(private.skills.dk.Death_Strike)
        end
    end,
    
    ["Pestilence (AOE)"] = function()
        local _, singleTargetMode = GetSetting("gui_Single_Target")
        
        if singleTargetMode then
            return false
        end
        for i = 1, #AgressiveEnemies do
            local enemy = AgressiveEnemies[i].guid
            if not ni.player.issilenced()
            and ni.spell.available(private.skills.dk.Pestilence, false)
            and ni.player.canattack_m("target")
            and #AgressiveEnemies >= 2
            and ni.unit.debuff("target", private.skills.dk.Frost_Fever, "player")
            and ni.unit.debuff("target", private.skills.dk.Blood_Plague, "player")
            and not ni.unit.debuff(enemy, private.skills.dk.Frost_Fever, "player")
            and not ni.unit.debuff(enemy, private.skills.dk.Blood_Plague, "player")
            and CanCast(false) then
                UpdateCastTime()
                return ni.spell.cast(private.skills.dk.Pestilence)
            end
        end
    end,
    
    ["Pestilence (debuff)"] = function()
        local _, singleTargetMode = GetSetting("gui_Single_Target")
        
        if singleTargetMode then
            return false
        end
        if not ni.player.issilenced()
        and ni.spell.available(private.skills.dk.Pestilence, false)
        and ni.player.canattack_m("target")
        and ni.unit.debuff("target", private.skills.dk.Frost_Fever, "player")
        and ni.unit.debuff("target", private.skills.dk.Blood_Plague, "player")
        and (ni.unit.debuffremaining("target", private.skills.dk.Frost_Fever, "player") <= 5
            or ni.unit.debuffremaining("target", private.skills.dk.Blood_Plague, "player") <= 5)
        and CanCast(false) then
            UpdateCastTime()
            return ni.spell.cast(private.skills.dk.Pestilence)
        end
    end,
    
    ["Death and Decay"] = function()
        local _, singleTargetMode = GetSetting("gui_Single_Target")
        
        if singleTargetMode then
            return false
        end
        if not ni.player.issilenced()
        and ni.spell.available(private.skills.dk.Death_and_Decay, false)
        and #AgressiveEnemies >= 3
        and CanCast(false) then
            UpdateCastTime()
            return ni.spell.castat(private.skills.dk.Death_and_Decay, "player")
        end
    end,
    
    ["Blood Boil"] = function()
        local _, singleTargetMode = GetSetting("gui_Single_Target")
        
        if singleTargetMode then
            return false
        end
        for i = 1, #AgressiveEnemies do
            local enemy = AgressiveEnemies[i].guid
            if not ni.player.issilenced()
            and ni.spell.available(private.skills.dk.Blood_Boil, false)
            and #AgressiveEnemies >= 3
            and ni.unit.debuff(enemy, private.skills.dk.Frost_Fever, "player")
            and ni.unit.debuff(enemy, private.skills.dk.Blood_Plague, "player")
            and CanCast(false) then
                UpdateCastTime()
                return ni.spell.cast(private.skills.dk.Blood_Boil)
            end
        end
    end,
    
    ["Mind Freeze"] = function()
        local _, kick_enabled = GetSetting("kick_gui")
        
        for i = 1, #HighRangeEnemies do
            local caster = HighRangeEnemies[i].guid
            local cast = UnitCastingInfo(caster)
            local channel = UnitChannelInfo(caster)
            
            if UnitAffectingCombat("player")
            and not ni.player.issilenced()
            and ni.spell.shouldinterrupt(caster)
            and ni.spell.available(private.skills.dk.Mind_Freeze, true)
            and (((NPC_CASTS[cast] or NPC_CASTS[channel])
            and (ni.unit.castingpercent(caster) >= 35 or ni.unit.channelpercent(caster) >= 1))
            or (kick_enabled and ((ni.unit.iscasting(caster) and ni.unit.castingpercent(caster) >= 35) or (ni.unit.ischanneling(caster) and ni.unit.channelpercent(caster) >= 1))))
            and ni.spell.valid(caster, private.skills.dk.Mind_Freeze, false, true, false)
            and CanCast(true) then
                UpdateCastTime()
                return ni.spell.cast(private.skills.dk.Mind_Freeze, caster)
            end
        end
    end,
    
    ["Horn of Winter"] = function()
        if ni.player.buff(private.skills.dk.Strength_of_Earth) then
            return false
        end
        
        if not ni.player.issilenced()
        and ni.player.buffremaining(private.skills.dk.Horn_of_Winter) < 35
        and ni.spell.available(private.skills.dk.Horn_of_Winter, false)
        and CanCast(false) then
            UpdateCastTime()
            return ni.spell.cast(private.skills.dk.Horn_of_Winter)
        end
    end,
    
    ["Death Coil"] = function()
        if ni.spell.available(private.skills.dk.Death_Coil, false)
        and ni.spell.valid("target", private.skills.dk.Death_Coil, true, true)
        and ni.player.power() > 70
        and not ni.player.inmelee("target")
        and CanCast(false) then
            UpdateCastTime()
            return ni.spell.cast(private.skills.dk.Death_Coil)
        end
    end,
    
    ["Reaping"] = function()
        local _, singleTargetMode = GetSetting("gui_Single_Target")
        
        if not singleTargetMode then
            if not ni.player.isdisarmed()
            and ni.spell.available(private.skills.dk.Reaping, false)
            and ni.player.canattack_m("target")
            and CanCast(false) then
                local hysteria_buff = ni.player.buff(private.skills.dk.Hysteria)
                if (hysteria_buff and ni.player.buffremaining(private.skills.dk.Hysteria) < 15)
                or ni.player.buffstacks(private.skills.dk.Empower_Reaping) == 3
                or ni.rune.available() == 0
                or ni.player.power() == 100 then
                    UpdateCastTime()
                    return ni.spell.cast(private.skills.dk.Reaping)
                end
            end
        end
        if singleTargetMode then
            if not ni.player.issilenced()
            and ni.spell.available(private.skills.dk.Death_Coil, false)
            and ni.spell.valid("target", private.skills.dk.Death_Coil, true, true)
            and CanCast(false) then
                if ni.rune.available() == 0
                or ni.player.power() == 100 then
                    UpdateCastTime()
                    return ni.spell.cast(private.skills.dk.Death_Coil)
                end
            end
        end
    end,
    
    ["Empower Rune Weapon"] = function()
        if not ni.player.issilenced()
        and ni.rune.available() == 0
        and ni.spell.cd(private.skills.dk.Blood_Tap) ~= 0
        and ni.spell.available(private.skills.dk.Empower_Rune_Weapon, true)
        and ni.unit.isboss("target")
        and CanCast(true) then
            UpdateCastTime()
            return ni.spell.cast(private.skills.dk.Empower_Rune_Weapon)
        end
    end,
    
    ["Power"] = function()
        if ni.player.buff(private.buffs.paladin.Hand_of_Protection) then
            CancelUnitBuff("player", private.buffs.paladin.Hand_of_Protection)
        end
        
        if ni.player.buff(private.skills.dk.Hysteria)
        and not UnitAffectingCombat("player") then
            CancelUnitBuff("player", private.skills.dk.Hysteria)
        end
    end,
    
    ["Dark Command"] = function()
        if not ni.player.buff(private.buffs.dk.Frost_Power) then
            return
        end
        
        for _, ProtectFriend in ipairs(ni.members) do
            if not private.tank(ProtectFriend.unit) then
                for _, enemy in ipairs(HighRangeEnemies) do
                    local lowthreatunit = enemy.guid
                    
                    if not ni.player.issilenced()
                    and ni.spell.available(private.skills.dk.Dark_Command, true)
                    and UnitAffectingCombat("player")
                    and ni.unit.threat(ProtectFriend.unit, lowthreatunit) == 3
                    and ni.unit.unitstargeting(ProtectFriend.unit, lowthreatunit)
                    and IsMonsterBlacklisted(lowthreatunit)
                    and HasBlacklistedDebuff(lowthreatunit)
                    and ni.spell.valid(lowthreatunit, private.skills.dk.Dark_Command, false, true, false)
                    and GetTime() - LastTaunt > 1
                    and CanCast(true) then
                        LastTaunt = GetTime()
                        UpdateCastTime()
                        return ni.spell.cast(private.skills.dk.Dark_Command, lowthreatunit)
                    end
                end
            end
        end
    end,
    
    ["Green Shield"] = function()
        local _, SavesisOn = GetSetting("gui_Saves")
        local CastingEnemyPVE = ni.player.enemiesinrange(30)
        
        for i = 1, #CastingEnemyPVE do
            local refunit = CastingEnemyPVE[i].guid
            if SavesisOn
            and ni.spell.available(private.skills.dk.Green_Shield, true)
            and ni.player.power() >= 20
            and ni.unit.unitstargeting(refunit, "player")
            and not UnitIsUnit(refunit, "target")
            and ni.unit.iscasting(refunit)
            and ni.unit.castingpercent(refunit) >= 85
            and CanCast(true) then
                UpdateCastTime()
                return ni.spell.cast(private.skills.dk.Green_Shield)
            end
        end
    end,
    
    ["Rase"] = function()
        if ni.player.buff(private.buffs.dk.Frost_Power) then
            if not ni.player.buff(private.constellation.Dragon_Passive_Tank)
            and ni.spell.available(private.constellation.Dragon_Passive_Tank, true)
            and CanCast(true) then
                UpdateCastTime()
                return ni.spell.cast(private.constellation.Dragon_Passive_Tank)
            end
        else
            if not ni.player.buff(private.constellation.Dragon_Passive_DD)
            and ni.spell.available(private.constellation.Dragon_Passive_DD, true)
            and CanCast(true) then
                UpdateCastTime()
                return ni.spell.cast(private.constellation.Dragon_Passive_DD)
            end
        end
        
        if not ni.player.issilenced()
        and ni.spell.available(private.skills.dk.Rase_DragonFlame, true)
        and ni.spell.valid("target", private.skills.dk.Rase_DragonFlame, true, true, false)
        and UnitAffectingCombat("player")
        --and ni.player.canattack_m("target")
        and GetTime() - LastRase > 19
        and CanCast(true) then
            LastRase = GetTime()
            UpdateCastTime()
            return ni.spell.cast(private.skills.dk.Rase_DragonFlame, "target")
        end
    end,
    
    ["Hysteria"] = function()
        if not ni.player.issilenced()
        and ni.unit.isboss("target")
        and ni.spell.available(private.skills.dk.Hysteria, true)
        and ni.unit.ttd("target") >= 10
        and UnitAffectingCombat("player")
        and ni.player.canattack_m("target")
        and CanCast(true) then
            UpdateCastTime()
            return ni.spell.cast(private.skills.dk.Hysteria)
        end
    end,
    
    ["Weapon_dance"] = function()
        if not ni.player.isdisarmed()
        and (ni.unit.isboss("target") or #AgressiveEnemies >= 3)
        and ni.spell.available(private.skills.dk.Dancing_Weapon, false)
        and ni.spell.valid("target", private.skills.dk.Icy_Touch, true, true, false)
        and CanCast(false) then
            UpdateCastTime()
            return ni.spell.cast(private.skills.dk.Dancing_Weapon)
        end
    end,
    
    ["Rune Tap"] = function()
        if UnitAffectingCombat("player")
        and not ni.player.issilenced()
        and ni.spell.available(private.skills.dk.Rune_Tap, false)
        and CanCast(false) then
            
            local has_defensive_buff = ni.player.buff(private.skills.dk.Icebound_Fortitude)
                or ni.player.buff(private.skills.dk.Vampiric_Blood)
            
            if has_defensive_buff and ni.player.hp() < 33 then
                UpdateCastTime()
                return ni.spell.cast(private.skills.dk.Rune_Tap)
            end
            
            if not has_defensive_buff and ni.player.hp() < 50 then
                UpdateCastTime()
                return ni.spell.cast(private.skills.dk.Rune_Tap)
            end
        end
    end,
    
    ["Blood Tap"] = function()
        if not ni.player.issilenced()
        and ni.rune.bloodrunecd() == 2
        and ni.spell.cd(private.skills.dk.Blood_Tap) == 0
        and CanCast(true) then
            UpdateCastTime()
            return ni.spell.cast(private.skills.dk.Blood_Tap)
        end
    end,
    
    ["Auto Saves"] = function()
        local _, SavesisOn = GetSetting("gui_Saves")
        
        if not SavesisOn or not UnitAffectingCombat("player") or ni.player.issilenced() then
            return
        end
        
        if ni.player.power() >= 20
        and ni.spell.available(private.skills.dk.Vampiric_Blood, false)
        and ni.player.hp() < 43
        and CanCast(false) then
            UpdateCastTime()
            return ni.spell.cast(private.skills.dk.Vampiric_Blood)
        end
        
        if ni.spell.available(private.skills.dk.Raise_Dead, false)
        and ni.spell.available(private.skills.dk.Death_Pact)
        and ni.player.power() >= 40
        and ni.spell.cd(private.skills.dk.Vampiric_Blood) ~= 0
        and ni.player.hp() <= 43
        and ni.player.hasitem(37201)
        and CanCast(false) then
            UpdateCastTime()
            return ni.spell.cast(private.skills.dk.Raise_Dead)
        end
        
        if ni.spell.cd(private.skills.dk.Raise_Dead) >= 155
        and ni.spell.available(private.skills.dk.Death_Pact, false)
        and ni.player.power() >= 40
        and ni.player.hp() < 100
        and GetTime() - LastPact > 60
        and CanCast(false) then
            LastPact = GetTime()
            UpdateCastTime()
            return ni.spell.cast(private.skills.dk.Death_Pact)
        end
    end,
    
    ["Trinkets"] = function()
        local _, trinkets_enabled = GetSetting("gui_Trinkets")
        
        if trinkets_enabled
        and ni.player.canattack_m("target")
        and UnitAffectingCombat("player")
        and CanCast(true) then
            if ni.player.slotcastable(13)
            and ni.player.slotcd(13) == 0
            and (ni.player.buff(305095) or ni.player.buff(312259)) then
                return ni.player.useinventoryitem(13)
            end
            
            if ni.player.slotcastable(14)
            and ni.player.slotcd(14) == 0 then
                return ni.player.useinventoryitem(14)
            end
        end
    end,
}

ni.bootstrap.profile("BDK DD", schedule, functions, gui_load, gui_unload)