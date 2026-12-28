--- Boss Bounties, by NickTG. v1.0.0.
--- Every Boss Blind pays one fixed bounty. Beat The Manacle, get +1 hand size;
--- beat The Wall, every later blind needs 10% fewer chips. After the boss, Cash Out
--- opens a small pack holding that boss's bounty card: take it and it applies.
---
--- 22 bounties apply as soon as you take them. The Hook, The Flint, The Serpent and
--- Cerulean Bell open a choosing screen; Amber Acorn and Crimson Heart act on a
--- highlighted Joker. Each card shows its boss's own animated chip, drawn from the
--- game's files at runtime.
---
--- Line numbers in the comments point into the game code as it runs (the lovely dump,
--- "dump/") and Steamodded 1.0.0~BETA-1620a ("smods/"). The pack pipeline comes from
--- the earlier BossRewards mod; comments marked "v1" explain why it works the way it does.

local THIS_MOD = SMODS.current_mod          -- must be captured at load time
local cfg      = THIS_MOD.config

if cfg.enabled   == nil then cfg.enabled   = true  end
if cfg.test_mode == nil then cfg.test_mode = false end
local CONFIG_VERSION = 1
if cfg.cfg_version ~= CONFIG_VERSION then cfg.cfg_version = CONFIG_VERSION end

local BOSS_RED = HEX('AD5353')   -- G.C.BLIND_SIZE (Nick's pick, 16 Oct)
local RED_DARK = HEX('7A3A3A')

local BB = {
    order = {},      -- bounty center keys, in the plan's table order
    by_blind = {},   -- 'bl_manacle' -> 'c_ntgbb_manacle'
    blind_of = {},   -- 'c_ntgbb_manacle' -> 'bl_manacle'
    label = {},      -- center key -> 'The Manacle'
    -- Session state, deliberately not saved (v1): Game:start_run resets it.
    saved = true, shop_ready = false, shop_loading = false,
    open = nil, deferred_shop = false,
}

THIS_MOD.BB = BB   -- read by the rig tests
local function log(msg) sendInfoMessage(msg, 'BossBounties') end

--- The run's saved state, created lazily so older saves pick it up.
local function run_state()
    local g = G.GAME
    g.ntgbb = g.ntgbb or {}
    local st = g.ntgbb
    st.queue = st.queue or {}
    st.arm_pending = st.arm_pending or 0
    st.arm_active = st.arm_active or 0
    st.tooth_taken = st.tooth_taken or 0
    st.wall = st.wall or 0
    st.interest_bonus = st.interest_bonus or 0
    st.count = st.count or {}
    st.taken = st.taken or {}   -- bounty center key -> times taken (Run Info's Bounties tab)
    return st
end

----------------------------------------------------------------------
-- Art: placeholder faces, one per boss in that boss's colour (tools/make_faces.py).
----------------------------------------------------------------------
SMODS.Atlas { key = 'bounties', path = 'bounties.png', px = 71, py = 95 }

----------------------------------------------------------------------
-- The card type. Its key is NOT prefixed (smods/src/game_object.lua:1089), so it
-- must differ from BossRewards v1's 'BossReward' (verify_A, 2c).
----------------------------------------------------------------------
SMODS.ConsumableType {
    key = 'BossBounty',
    primary_colour = BOSS_RED,
    secondary_colour = BOSS_RED,
    collection_rows = { 7, 7 },
    loc_txt = {
        name = 'Boss Bounty',
        collection = 'Boss Bounties',
        undiscovered = { name = 'Not Discovered', text = { 'Beat this Boss Blind', 'to see its bounty' } },
    },
}

--- The bounty queue entry for the card being used, handed over by BB.take.
local function juice(card, sound)
    G.E_MANAGER:add_event(Event({ trigger = 'after', delay = 0.4, func = function()
        play_sound(sound or 'tarot1')
        card:juice_up(0.3, 0.5)
        return true
    end }))
end

--- The boss's own chip, drawn on its card at runtime from the game's BlindChips
--- animation atlas (dump/game.lua:1038: 34x34 cells, 21 frames; P_BLINDS pos), so
--- the mod ships none of the game's art. One shared sprite per boss, drawn the way
--- the game draws a seal over a card (draw_major = the card, so it tilts and dissolves
--- with it; dump/card.lua:4938). CHIP_Y is the socket's top edge in 1x pixels, from
--- tools/make_faces.py; the chip is centred across the card.
local CHIP_Y = { hook = 17, club = 17, goad = 17, head = 17, window = 17, manacle = 17, psychic = 17, pillar = 17, house = 17, wall = 17, wheel = 17, arm = 17, fish = 17, water = 17, mouth = 17, needle = 17, flint = 17, mark = 17, tooth = 17, eye = 17, plant = 17, serpent = 17, ox = 17, acorn = 17, bell = 28, heart = 28, leaf = 17, vessel = 28 }
BB.chips = {}

local function chip_sprite(blind)
    local atlas = G.ANIMATION_ATLAS and G.ANIMATION_ATLAS.blind_chips
    local b = G.P_BLINDS and G.P_BLINDS[blind]
    if not (atlas and b and b.pos) then return nil end
    local s = BB.chips[blind]
    --- A removed sprite (Game:delete_run clears the stage's nodes, dump/game.lua:1179)
    --- leaves G.ANIMATIONS and would freeze on one frame, so it is rebuilt.
    if s and s.atlas == atlas and not s.REMOVED then return s end
    s = AnimatedSprite(0, 0, 1, 1, atlas, b.pos)
    s.states.hover.can = false
    s.states.click.can = false
    s.states.drag.can = false
    s.states.collide.can = false
    BB.chips[blind] = s
    return s
end

function BB.draw_chip(card, blind, key)
    local center = card and card.children and card.children.center
    local s = center and chip_sprite(blind)
    if not s then return end
    local vt = center.VT
    local k = vt.scale or 1
    --- prep_draw (dump/functions/misc_functions.lua:894) adds the offset before scaling,
    --- so it is given in drawn units: the card's width and height times its scale.
    local mx = k * vt.w * (71 - 34) / 2 / 71
    local my = k * vt.h * (CHIP_Y[key] or 17) / 95
    --- ...and before the rotation, so it is turned with the card or the chip slides
    --- off its socket while the card tilts or juices.
    local r = vt.r or 0
    if r ~= 0 then
        local c, sn = math.cos(r), math.sin(r)
        mx, my = mx * c - my * sn, mx * sn + my * c
    end
    s.role.draw_major = card
    s:draw_shader('dissolve', nil, nil, nil, center, 0, 0, mx, my)
end

--- Every bounty: never spawns on its own, always usable, and calls BB.take first so
--- its queue entry is gone before the pack closes (v1).
local function bounty(def)
    local key = 'c_ntgbb_' .. def.key
    SMODS.Consumable {
        key = def.key,
        set = 'BossBounty',
        atlas = 'bounties',
        pos = def.pos,
        name = 'Bounty: ' .. def.boss,   -- what RunLogger writes
        loc_txt = { name = def.boss .. ' Bounty', text = def.text },
        config = {},
        cost = 0,
        unlocked = true,
        discovered = true,
        in_pool = function(self, args) return false end,
        can_use = def.can_use or function(self, card) return true end,
        loc_vars = def.loc_vars,
        draw = function(self, card, layer) BB.draw_chip(card, def.blind, def.key) end,
        use = function(self, card, area, copier)
            local entry = BB.take(self.key) or {}
            def.use(self, card, entry.data or {})
        end,
    }
    BB.order[#BB.order + 1] = key
    BB.pos = BB.pos or {}
    BB.pos[key] = def.pos.y * 7 + def.pos.x
    BB.by_blind[def.blind] = key
    BB.blind_of[key] = def.blind
    BB.label[key] = def.boss
end

----------------------------------------------------------------------
-- Helpers for the deck-wide bounties.
----------------------------------------------------------------------
--- A card's printed suit, never stretched by Smeared Joker or Wild Cards; Stone
--- Cards have none (Nick, 16 Oct: skip them).
local function printed_suit(c)
    if SMODS.has_no_suit(c) then return nil end
    return c.base and c.base.suit
end

--- Jack, Queen or King by RANK. is_face() is true for every card under Pareidolia
--- (dump/card.lua:1177-1185), so it is not used (verify_B, Mark and Plant).
local function face_by_rank(c)
    if SMODS.has_no_rank(c) then return false end
    local r = c.base and SMODS.Ranks[c.base.value]
    return r and r.face and true or false
end

--- Adds a permanent bonus to every matching card in the deck. Hiker's field for
--- chips (dump/card.lua:3482-3483), perma_mult for Mult; both score and survive
--- saves, enhancement changes and copies (verify_B).
local function buff_cards(match, field, amount, colour)
    local n = 0
    for _, c in ipairs(G.playing_cards or {}) do
        if match(c) then
            c.ability[field] = (c.ability[field] or 0) + amount
            n = n + 1
        end
    end
    return n
end

local function suit_bounty(def)
    bounty {
        key = def.key, blind = def.blind, boss = def.boss, pos = def.pos,
        text = {
            'Every {C:' .. def.colour .. '}' .. def.single .. '{} in your deck',
            'gains {C:chips}+20{} Chips, permanently',
            '{C:inactive}(Cards you own now, by printed suit){}',
        },
        use = function(self, card)
            juice(card)
            local n = buff_cards(function(c) return printed_suit(c) == def.suit end, 'perma_bonus', 20)
            log(def.boss .. ' bounty: +20 chips on ' .. n .. ' ' .. def.suit)
            delay(0.6)
        end,
    }
end

----------------------------------------------------------------------
-- THE BOUNTIES, in the plan's table order; the six picker bounties come after Violet Vessel.
----------------------------------------------------------------------
suit_bounty { key = 'club',   blind = 'bl_club',   boss = 'The Club',   pos = { x = 1, y = 0 }, suit = 'Clubs',    single = 'Club',    colour = 'clubs' }
suit_bounty { key = 'goad',   blind = 'bl_goad',   boss = 'The Goad',   pos = { x = 2, y = 0 }, suit = 'Spades',   single = 'Spade',   colour = 'spades' }
suit_bounty { key = 'head',   blind = 'bl_head',   boss = 'The Head',   pos = { x = 3, y = 0 }, suit = 'Hearts',   single = 'Heart',   colour = 'hearts' }
suit_bounty { key = 'window', blind = 'bl_window', boss = 'The Window', pos = { x = 4, y = 0 }, suit = 'Diamonds', single = 'Diamond', colour = 'diamonds' }

--- Paint Brush's line (dump/card.lua:2284-2285); immediate under smods.
bounty {
    key = 'manacle', blind = 'bl_manacle', boss = 'The Manacle', pos = { x = 5, y = 0 },
    text = { '{C:attention}+1{} hand size' },
    use = function(self, card) juice(card); G.hand:change_size(1); delay(0.6) end,
}

--- Overstock (dump/card.lua:2229-2232 -> common_events.lua:1329). Before the shop is
--- built only joker_max changes, and the shop builds with it (verify_A).
bounty {
    key = 'psychic', blind = 'bl_psychic', boss = 'The Psychic', pos = { x = 6, y = 0 },
    text = { '{C:attention}+1{} card slot', 'available in the shop' },
    use = function(self, card)
        juice(card)
        G.E_MANAGER:add_event(Event({ func = function() change_shop_size(1); return true end }))
        delay(0.6)
    end,
}

--- The cards are flagged while The Pillar is the blind (calculate, below).
bounty {
    key = 'pillar', blind = 'bl_pillar', boss = 'The Pillar', pos = { x = 0, y = 1 },
    text = {
        'Every card you played against',
        'The Pillar gains {C:chips}+20{} Chips, permanently',
    },
    use = function(self, card)
        juice(card)
        local n = buff_cards(function(c) return c.ability.ntgbb_pillar end, 'perma_bonus', 20)
        for _, c in ipairs(G.playing_cards or {}) do c.ability.ntgbb_pillar = nil end
        log('The Pillar bounty: +20 chips on ' .. n .. ' cards')
        delay(0.6)
    end,
}

local function queue_sub(kind)
    local st = run_state()
    table.insert(st.queue, 1, { kind = kind })
    BB.saved = false
    log('Pack queued: ' .. kind)
end

bounty {
    key = 'house', blind = 'bl_house', boss = 'The House', pos = { x = 1, y = 1 },
    text = { 'Open a free', '{C:attention}Mega Standard Pack{}' },
    use = function(self, card) juice(card); queue_sub('standard') end,
}

--- ante_scaling feeds both the blind-select number (dump/functions/UI_definitions.lua:1697)
--- and the blind itself (dump/blind.lua:132), and is saved. Repeats multiply.
bounty {
    key = 'wall', blind = 'bl_wall', boss = 'The Wall', pos = { x = 2, y = 1 },
    text = { 'Every future blind needs', '{C:attention}10%{} fewer chips', '{C:inactive}(Repeats multiply){}' },
    use = function(self, card)
        juice(card)
        local st = run_state()
        G.GAME.starting_params.ante_scaling = (G.GAME.starting_params.ante_scaling or 1) * 0.9
        st.wall = st.wall + 1
        log('The Wall bounty: ante_scaling now ' .. tostring(G.GAME.starting_params.ante_scaling))
        delay(0.6)
    end,
}

bounty {
    key = 'wheel', blind = 'bl_wheel', boss = 'The Wheel', pos = { x = 3, y = 1 },
    text = { 'Gain a {C:dark_edition}Negative{}', '{C:attention}Oops! All 6s{}' },
    use = function(self, card)
        G.E_MANAGER:add_event(Event({ trigger = 'after', delay = 0.4, func = function()
            play_sound('timpani')
            SMODS.add_card({ key = 'j_oops', area = G.jokers, edition = 'e_negative' })
            card:juice_up(0.3, 0.5)
            return true
        end }))
        delay(0.6)
    end,
}

--- Stored now, switched on by the next blind actually played (calculate, below).
bounty {
    key = 'arm', blind = 'bl_arm', boss = 'The Arm', pos = { x = 4, y = 1 },
    text = {
        'In the next blind you play,',
        'every hand you play gains',
        '{C:attention}+1{} level for its type',
    },
    use = function(self, card)
        juice(card)
        local st = run_state()
        st.arm_pending = st.arm_pending + 1
        log('The Arm bounty: ' .. st.arm_pending .. ' level(s) per hand next blind')
        delay(0.6)
    end,
}

bounty {
    key = 'fish', blind = 'bl_fish', boss = 'The Fish', pos = { x = 5, y = 1 },
    text = { 'Open a free', '{C:attention}Mega Arcana Pack{}' },
    use = function(self, card) juice(card); queue_sub('arcana') end,
}

--- Wasteful (dump/card.lua:2287-2289). Cash Out already set this round's discards,
--- hence the ease (verify_A).
bounty {
    key = 'water', blind = 'bl_water', boss = 'The Water', pos = { x = 6, y = 1 },
    text = { '{C:red}+1{} discard, permanently' },
    use = function(self, card)
        juice(card)
        G.GAME.round_resets.discards = G.GAME.round_resets.discards + 1
        ease_discard(1)
        delay(0.6)
    end,
}

--- The hand type was captured when The Mouth died (the blind is wiped at Cash Out,
--- dump/blind.lua:362-366, verify_B).
bounty {
    key = 'mouth', blind = 'bl_mouth', boss = 'The Mouth', pos = { x = 0, y = 2 },
    text = { 'The hand type you played', 'gains {C:attention}+2{} levels' },
    use = function(self, card, data)
        local hand = data.hand
        if not (hand and G.GAME.hands[hand]) then hand = G.GAME.last_hand_played end
        if hand and G.GAME.hands[hand] then
            level_up_hand(card, hand, nil, 2)
            log('The Mouth bounty: ' .. hand .. ' +2 levels')
        end
    end,
}

--- Grabber (dump/card.lua:2280-2283).
bounty {
    key = 'needle', blind = 'bl_needle', boss = 'The Needle', pos = { x = 1, y = 2 },
    text = { '{C:blue}+1{} hand, permanently' },
    use = function(self, card)
        juice(card)
        G.GAME.round_resets.hands = G.GAME.round_resets.hands + 1
        ease_hands_played(1)
        delay(0.6)
    end,
}

bounty {
    key = 'mark', blind = 'bl_mark', boss = 'The Mark', pos = { x = 3, y = 2 },
    text = { 'Every Jack, Queen and King', 'in your deck gains {C:mult}+2{} Mult,', 'permanently' },
    use = function(self, card)
        juice(card)
        local n = buff_cards(face_by_rank, 'perma_mult', 2)
        log('The Mark bounty: +2 Mult on ' .. n .. ' face cards')
        delay(0.6)
    end,
}

--- The count was kept while The Tooth was the blind (calculate) and captured when
--- it died. It pays back double what was actually taken.
bounty {
    key = 'tooth', blind = 'bl_tooth', boss = 'The Tooth', pos = { x = 4, y = 2 },
    text = { 'Get back {C:money}double{} what', 'The Tooth took from you' },
    use = function(self, card, data)
        local n = tonumber(data.tooth) or 0
        G.E_MANAGER:add_event(Event({ trigger = 'after', delay = 0.4, func = function()
            play_sound('timpani')
            card:juice_up(0.3, 0.5)
            if n > 0 then ease_dollars(2 * n, true) end
            return true
        end }))
        log('The Tooth bounty: took $' .. n .. ', pays $' .. 2 * n)
        delay(0.6)
    end,
}

--- Black Hole's own sequence (dump/card.lua:1479-1502), hidden hands included.
bounty {
    key = 'eye', blind = 'bl_eye', boss = 'The Eye', pos = { x = 5, y = 2 },
    text = { '{C:attention}+1{} level to', 'every poker hand' },
    use = function(self, card)
        update_hand_text({ sound = 'button', volume = 0.7, pitch = 0.8, delay = 0.3 }, { handname = localize('k_all_hands'), chips = '...', mult = '...', level = '' })
        G.E_MANAGER:add_event(Event({ trigger = 'after', delay = 0.2, func = function()
            play_sound('tarot1'); card:juice_up(0.8, 0.5); G.TAROT_INTERRUPT_PULSE = true; return true end }))
        update_hand_text({ delay = 0 }, { mult = '+', StatusText = true })
        G.E_MANAGER:add_event(Event({ trigger = 'after', delay = 0.9, func = function()
            play_sound('tarot1'); card:juice_up(0.8, 0.5); return true end }))
        update_hand_text({ delay = 0 }, { chips = '+', StatusText = true })
        G.E_MANAGER:add_event(Event({ trigger = 'after', delay = 0.9, func = function()
            play_sound('tarot1'); card:juice_up(0.8, 0.5); G.TAROT_INTERRUPT_PULSE = nil; return true end }))
        update_hand_text({ sound = 'button', volume = 0.7, pitch = 0.9, delay = 0 }, { level = '+1' })
        delay(1.3)
        for k, _ in pairs(G.GAME.hands) do level_up_hand(card, k, true) end
        update_hand_text({ sound = 'button', volume = 0.7, pitch = 1.1, delay = 0 }, { mult = 0, chips = 0, handname = '', level = '' })
    end,
}

bounty {
    key = 'plant', blind = 'bl_plant', boss = 'The Plant', pos = { x = 6, y = 2 },
    text = { 'Every Jack, Queen and King', 'in your deck gains {C:chips}+20{} Chips,', 'permanently' },
    use = function(self, card)
        juice(card)
        local n = buff_cards(face_by_rank, 'perma_bonus', 20)
        log('The Plant bounty: +20 chips on ' .. n .. ' face cards')
        delay(0.6)
    end,
}

--- Interest pays min(floor($/5), cap/5) (dump/functions/state_events.lua:1075-1086), cap
--- 25 by default. The bonus is kept separately because Seed Money and Money Tree SET
--- the cap (dump/card.lua:2275-2279); the apply_to_run wrap below adds it back.
bounty {
    key = 'ox', blind = 'bl_ox', boss = 'The Ox', pos = { x = 1, y = 3 },
    text = { '{C:money}+$5{} maximum interest', 'per round', '{C:inactive}(Interest cap +$25){}' },
    use = function(self, card)
        juice(card, 'timpani')
        local st = run_state()
        st.interest_bonus = st.interest_bonus + 25
        G.GAME.interest_cap = (G.GAME.interest_cap or 25) + 25
        log('The Ox bounty: interest cap now ' .. G.GAME.interest_cap)
        delay(0.6)
    end,
}

--- Antimatter (dump/card.lua:2294-2299).
bounty {
    key = 'leaf', blind = 'bl_final_leaf', boss = 'Verdant Leaf', pos = { x = 5, y = 3 },
    text = { '{C:dark_edition}+1{} Joker slot' },
    use = function(self, card)
        juice(card)
        G.E_MANAGER:add_event(Event({ func = function()
            if G.jokers then G.jokers.config.card_limit = G.jokers.config.card_limit + 1 end
            return true
        end }))
        delay(0.6)
    end,
}

--- A real The Soul, Negative, marked so its Legendary comes out Negative and it can
--- be used with a full Joker row. The mark never survives a copy (copy_card wrap).
bounty {
    key = 'vessel', blind = 'bl_final_vessel', boss = 'Violet Vessel', pos = { x = 6, y = 3 },
    text = {
        'Gain a {C:dark_edition}Negative{} {C:spectral}The Soul{}.',
        'Its {C:legendary,E:1}Legendary{} is {C:dark_edition}Negative{} too',
        '{C:inactive}(Usable with a full Joker row){}',
    },
    use = function(self, card)
        G.E_MANAGER:add_event(Event({ trigger = 'after', delay = 0.4, func = function()
            play_sound('timpani')
            local soul = SMODS.add_card({ key = 'c_soul', area = G.consumeables, edition = 'e_negative' })
            soul.ability.ntgbb_vessel = true
            card:juice_up(0.3, 0.5)
            return true
        end }))
        delay(0.6)
    end,
}

----------------------------------------------------------------------
-- DROP 2: THE PICKER BOUNTIES. The Hook, The Flint, The Serpent, Cerulean Bell
-- open a choosing screen; Amber Acorn and Crimson Heart use a highlighted Joker.
--
-- THE SCREENS are v1's (BossRewards.lua:488-1099, shipped on Ep 020), unchanged in how
-- they work. Use on a picker bounty does not use the card: it opens an overlay (like
-- View Deck) while the bounty pack waits underneath. Confirm closes the screen and
-- then uses the card for real on that choice, so everything after Confirm is the
-- normal path of a card used from a pack (queue, pack close, saves: Drop 1's). Back
-- closes it with nothing spent; Skip on the pack still forfeits the bounty.
-- While it is open the game is paused, and nothing is saved, so a quit resumes from
-- the Cash Out save with the same bounty. Esc does nothing (no_esc). Mouse only, as v1
-- (a gamepad can only highlight the hand, dump/cardarea.lua:136).
----------------------------------------------------------------------
local LIGHT = HEX('F4C2C2')
local PICKERS = {}

local function hand_name(hand) return localize(hand, 'poker_hands') end

local function describe_front(key)
    local f = G.P_CARDS[key]
    if not f then return tostring(key) end
    local ok1, r = pcall(localize, f.value, 'ranks')
    local ok2, s = pcall(localize, f.suit, 'suits_plural')
    r = (ok1 and type(r) == 'string' and r ~= 'ERROR') and r or f.value
    s = (ok2 and type(s) == 'string' and s ~= 'ERROR') and s or f.suit
    return r .. ' of ' .. s
end

local function picker_status()
    local P = BB.picker
    if not P then return end
    local kind = P.spec.kind
    if kind == 'deck' then
        P.status = P.count .. ' / ' .. P.spec.max .. ' selected'
    elseif kind == 'hand' then
        local h = P.hand and G.GAME.hands[P.hand]
        P.status = h and (hand_name(P.hand) .. ': level ' .. (h.level or 1) .. ' -> ' .. 2 * (h.level or 1)) or 'Pick a poker hand'
    elseif kind == 'serpent' then
        local n = 0
        for i = 1, #P.fronts do if P.enh[i] then n = n + 1 end end
        P.status = n .. ' / ' .. #P.fronts .. ' chosen'
    end
end

local function picker_valid(P)
    if not P then return false end
    local kind = P.spec.kind
    if kind == 'deck' then return P.count >= P.spec.min and P.count <= P.spec.max end
    if kind == 'hand' then return P.hand ~= nil and G.GAME.hands[P.hand] ~= nil end
    if kind == 'serpent' then
        if #P.fronts == 0 then return false end
        for i = 1, #P.fronts do if not (P.enh[i] and G.P_CENTERS[P.enh[i]]) then return false end end
        return true
    end
    return false
end

local function row_can_highlight(self, card) return BB.picker ~= nil end
local function row_unhighlight_all(self) end

--- v1: a click on an unselected copy. max 1 moves the selection; past max is refused.
local function row_add(self, card, silent)
    local P = BB.picker
    local orig = card.ntgbb_orig
    if not (P and orig) or P.selected[orig] then return end
    if P.spec.max == 1 then
        for _, row in ipairs(P.rows or {}) do
            for i = #row.highlighted, 1, -1 do
                local h = row.highlighted[i]
                table.remove(row.highlighted, i)
                h:highlight(false)
            end
        end
        P.selected, P.count = {}, 0
    elseif P.count >= P.spec.max then
        card:highlight(false)
        return
    end
    self.highlighted[#self.highlighted + 1] = card
    card:highlight(true)
    P.selected[orig] = true
    P.count = P.count + 1
    picker_status()
    if not silent then play_sound('cardSlide1') end
end

--- v1: only a click without force changes the selection (a card leaving a row comes
--- with force, dump/cardarea.lua:102), so a page turn keeps it.
local function row_remove(self, card, force)
    for i = #self.highlighted, 1, -1 do
        if self.highlighted[i] == card then table.remove(self.highlighted, i); break end
    end
    card:highlight(false)
    local P = BB.picker
    if not force and P and card.ntgbb_orig and P.selected[card.ntgbb_orig] then
        P.selected[card.ntgbb_orig] = nil
        P.count = P.count - 1
        picker_status()
    end
end

--- v1: View Deck's rows (smods/src/overrides.lua:909-963), four suits a page, copies
--- of your cards at 0.7 scale; nothing in the deck moves until Confirm.
local function picker_rows()
    local P = BB.picker
    local by_suit, suit_order = {}, {}
    for i = #SMODS.Suit.obj_buffer, 1, -1 do
        local s = SMODS.Suit.obj_buffer[i]
        by_suit[s] = {}
        suit_order[#suit_order + 1] = s
    end
    local cards = {}
    for _, c in ipairs(G.playing_cards) do cards[#cards + 1] = c end
    table.sort(cards, function(a, b) return a:get_nominal('suit') > b:get_nominal('suit') end)
    for _, c in ipairs(cards) do
        if c.base.suit and by_suit[c.base.suit] then table.insert(by_suit[c.base.suit], c) end
    end
    local visible = {}
    for _, s in ipairs(suit_order) do if by_suit[s][1] then visible[#visible + 1] = s end end
    P.pages = math.max(1, math.ceil(#visible / 4))
    P.page = math.min(P.page or 1, P.pages)
    P.rows = {}
    local rows = {}
    for j = (P.page - 1) * 4 + 1, math.min(#visible, P.page * 4) do
        local list = by_suit[visible[j]]
        local area = CardArea(G.ROOM.T.x + 0.2 * G.ROOM.T.w / 2, G.ROOM.T.h, 6.5 * G.CARD_W, 0.6 * G.CARD_H, {
            card_limit = #list, type = 'title', view_deck = true, highlight_limit = P.spec.max,
            card_w = G.CARD_W * 0.7, draw_layers = { 'card' }, negative_info = 'playing_card',
        })
        area.can_highlight = row_can_highlight
        area.add_to_highlighted = row_add
        area.remove_from_highlighted = row_remove
        area.unhighlight_all = row_unhighlight_all
        for _, orig in ipairs(list) do
            local copy = copy_card(orig, nil, 0.7)
            copy.ntgbb_orig = orig
            copy.T.x = area.T.x + area.T.w / 2
            copy.T.y = area.T.y
            copy:hard_set_T()
            area:emplace(copy)
            if P.selected[orig] then
                area.highlighted[#area.highlighted + 1] = copy
                copy:highlight(true)
            end
        end
        P.rows[#P.rows + 1] = area
        rows[#rows + 1] = { n = G.UIT.R, config = { align = 'cm', padding = 0 }, nodes = { { n = G.UIT.O, config = { object = area } } } }
    end
    return rows
end

local function picker_body()
    local P = BB.picker
    local nodes = {
        { n = G.UIT.R, config = { align = 'cm' }, nodes = {
            { n = G.UIT.C, config = { align = 'cm', padding = 0.1, r = 0.1, colour = G.C.BLACK, emboss = 0.05 }, nodes = picker_rows() },
        } },
    }
    if P.pages > 1 then
        local options = {}
        for i = 1, P.pages do options[i] = localize('k_page') .. ' ' .. i .. '/' .. P.pages end
        nodes[#nodes + 1] = { n = G.UIT.R, config = { align = 'cm', padding = 0.05 }, nodes = {
            create_option_cycle({
                options = options, w = 4.5, cycle_shoulders = true, opt_callback = 'ntgbb_picker_page',
                current_option = P.page, colour = BOSS_RED, no_pips = true, focus_args = { snap_to = true, nav = 'wide' },
            }),
        } }
    end
    return { n = G.UIT.ROOT, config = { align = 'cm', colour = G.C.CLEAR }, nodes = nodes }
end

--- Run Info's poker hand row colour (dump/functions/UI_definitions.lua:3219); chosen turns boss red.
local function idle_colour() return darken(G.C.JOKER_GREY, 0.1) end

--- The Flint's list: the hands Run Info shows (decision 6), in Run Info's order
--- (smods/src/overrides.lua:1622-1627). Each row: level, name, chips X Mult now, and
--- after doubling.
local function visible_hands()
    local out = {}
    for _, h in ipairs(G.handlist or {}) do
        if G.GAME.hands[h] and SMODS.is_poker_hand_visible(h) then out[#out + 1] = h end
    end
    return out
end

local function chips_mult(chips, mult)
    return { n = G.UIT.C, config = { align = 'cm', padding = 0.05, colour = G.C.BLACK, r = 0.1 }, nodes = {
        { n = G.UIT.C, config = { align = 'cr', padding = 0.01, r = 0.1, colour = G.C.CHIPS, minw = 1.1 }, nodes = {
            { n = G.UIT.T, config = { text = number_format(chips, 1000000), scale = 0.4, colour = G.C.UI.TEXT_LIGHT } },
            { n = G.UIT.B, config = { w = 0.08, h = 0.01 } },
        } },
        { n = G.UIT.T, config = { text = 'X', scale = 0.4, colour = G.C.MULT } },
        { n = G.UIT.C, config = { align = 'cl', padding = 0.01, r = 0.1, colour = G.C.MULT, minw = 1.1 }, nodes = {
            { n = G.UIT.B, config = { w = 0.08, h = 0.01 } },
            { n = G.UIT.T, config = { text = number_format(mult, 1000000), scale = 0.4, colour = G.C.UI.TEXT_LIGHT } },
        } },
    } }
end

local function level_pill(level)
    return { n = G.UIT.C, config = { align = 'cm', padding = 0.01, r = 0.1, minw = 1.1, outline = 0.8, outline_colour = G.C.WHITE,
        colour = G.C.HAND_LEVELS[math.max(0, math.min(7, level))] }, nodes = {
        { n = G.UIT.T, config = { text = localize('k_level_prefix') .. level, scale = 0.4, colour = G.C.UI.TEXT_DARK } },
    } }
end

local function hand_row(hand)
    local h = G.GAME.hands[hand]
    local level = h.level or 1
    return { n = G.UIT.R, config = { align = 'cm', padding = 0.05, r = 0.1, emboss = 0.05, hover = true, shadow = true,
        colour = idle_colour(), button = 'ntgbb_pick_hand', func = 'ntgbb_hand_row', ntgbb_hand = hand,
        on_demand_tooltip = { text = localize(hand, 'poker_hand_descriptions'), filler = { func = create_UIBox_hand_tip, args = hand } } }, nodes = {
        level_pill(level),
        { n = G.UIT.C, config = { align = 'cl', minw = 3.6, maxw = 3.6 }, nodes = {
            { n = G.UIT.T, config = { text = '  ' .. hand_name(hand), scale = 0.4, colour = G.C.UI.TEXT_LIGHT, shadow = true } },
        } },
        chips_mult(h.chips, h.mult),
        { n = G.UIT.C, config = { align = 'cm', minw = 0.6 }, nodes = {
            { n = G.UIT.T, config = { text = '->', scale = 0.4, colour = G.C.UI.TEXT_LIGHT, shadow = true } },
        } },
        level_pill(level * 2),
        chips_mult(h.chips * 2, h.mult * 2),
    } }
end

local function hand_body()
    local hands = visible_hands()
    local per_col = #hands > 12 and math.ceil(#hands / 2) or #hands
    local cols = {}
    for i, hand in ipairs(hands) do
        local c = math.ceil(i / per_col)
        cols[c] = cols[c] or { n = G.UIT.C, config = { align = 'tm', padding = 0.05 }, nodes = {} }
        table.insert(cols[c].nodes, hand_row(hand))
    end
    return { n = G.UIT.C, config = { align = 'cm', padding = 0.1, r = 0.1, colour = G.C.BLACK, emboss = 0.05 }, nodes = {
        { n = G.UIT.R, config = { align = 'cm' }, nodes = cols },
    } }
end

G.FUNCS.ntgbb_hand_row = function(e)
    local P = BB.picker
    e.config.colour = (P and P.hand == e.config.ntgbb_hand) and BOSS_RED or idle_colour()
end

G.FUNCS.ntgbb_pick_hand = function(e)
    local P = BB.picker
    if not (P and e.config.ntgbb_hand) then return end
    P.hand = e.config.ntgbb_hand
    picker_status()
end

--- The Serpent's screen: one row per rolled card, each row that card's own rank and
--- suit drawn with every enhancement (G.P_CENTER_POOLS.Enhanced, 8 in vanilla), one
--- pick per row (decision 8: you see each card before choosing). v1's seal row
--- pattern (v1:834-863) with the enhancement set instead of a seal.
local function enh_add(self, card, silent)
    local P = BB.picker
    if not (P and card.ntgbb_enh and card.ntgbb_row) then return end
    for i = #self.highlighted, 1, -1 do
        local h = self.highlighted[i]
        table.remove(self.highlighted, i)
        h:highlight(false)
    end
    self.highlighted[#self.highlighted + 1] = card
    card:highlight(true)
    P.enh[card.ntgbb_row] = card.ntgbb_enh
    picker_status()
    if not silent then play_sound('cardSlide1') end
end

local function enh_remove(self, card, force)
    for i = #self.highlighted, 1, -1 do
        if self.highlighted[i] == card then table.remove(self.highlighted, i); break end
    end
    card:highlight(false)
    local P = BB.picker
    if not force and P and card.ntgbb_row and P.enh[card.ntgbb_row] == card.ntgbb_enh then
        P.enh[card.ntgbb_row] = nil
        picker_status()
    end
end

local function enhancement_keys()
    local t = {}
    for _, center in ipairs(G.P_CENTER_POOLS.Enhanced or {}) do
        if center.key and G.P_CENTERS[center.key] then t[#t + 1] = center.key end
    end
    return t
end

local function serpent_body()
    local P = BB.picker
    local enhs = enhancement_keys()
    local rows = {}
    P.rows = {}
    for i, fk in ipairs(P.fronts) do
        local area = CardArea(G.ROOM.T.x + 0.2 * G.ROOM.T.w / 2, G.ROOM.T.h, math.max(1, #enhs) * G.CARD_W * 0.75, 0.75 * G.CARD_H, {
            card_limit = math.max(1, #enhs), type = 'title', highlight_limit = 1,
            card_w = G.CARD_W * 0.7, draw_layers = { 'card' },
        })
        area.can_highlight = row_can_highlight
        area.add_to_highlighted = enh_add
        area.remove_from_highlighted = enh_remove
        area.unhighlight_all = row_unhighlight_all
        for _, ek in ipairs(enhs) do
            local c = Card(area.T.x + area.T.w / 2, area.T.y, G.CARD_W * 0.7, G.CARD_H * 0.7, G.P_CARDS[fk], G.P_CENTERS[ek])
            c.ntgbb_enh, c.ntgbb_row = ek, i
            area:emplace(c)
            if P.enh[i] == ek then
                area.highlighted[#area.highlighted + 1] = c
                c:highlight(true)
            end
        end
        P.rows[#P.rows + 1] = area
        rows[#rows + 1] = { n = G.UIT.R, config = { align = 'cm', padding = 0.03 }, nodes = {
            { n = G.UIT.C, config = { align = 'cm', minw = 2.2 }, nodes = {
                { n = G.UIT.T, config = { text = describe_front(fk), scale = 0.38, colour = G.C.UI.TEXT_LIGHT, shadow = true } },
            } },
            { n = G.UIT.O, config = { object = area } },
        } }
    end
    return { n = G.UIT.C, config = { align = 'cm', padding = 0.1, r = 0.1, colour = G.C.BLACK, emboss = 0.05 }, nodes = rows }
end

local function text_row_light(text)
    return { n = G.UIT.R, config = { align = 'cm', padding = 0.02 }, nodes = {
        { n = G.UIT.T, config = { text = text, scale = 0.35, colour = G.C.UI.TEXT_LIGHT } },
    } }
end

local function picker_button(label, scale, minh, colour, button, func)
    return { n = G.UIT.R, config = { align = 'cm', padding = 0.05 }, nodes = {
        { n = G.UIT.C, config = { align = 'cm', minw = 2.8, minh = minh, padding = 0.1, r = 0.1, hover = true, shadow = true,
            colour = colour, button = button, func = func }, nodes = {
            { n = G.UIT.T, config = { text = label, scale = scale, colour = G.C.UI.TEXT_LIGHT, shadow = true } },
        } },
    } }
end

local function picker_definition()
    local P = BB.picker
    local info = { n = G.UIT.C, config = { align = 'cm', padding = 0.1, minw = 3.4 }, nodes = {
        { n = G.UIT.R, config = { align = 'cm', padding = 0.08 }, nodes = {
            { n = G.UIT.T, config = { text = P.spec.title, scale = 0.6, colour = G.C.WHITE, shadow = true } },
        } },
        text_row_light(P.spec.line1),
        text_row_light(P.spec.line2),
        { n = G.UIT.R, config = { align = 'cm', padding = 0.15 }, nodes = {
            { n = G.UIT.T, config = { ref_table = P, ref_value = 'status', scale = 0.4, colour = LIGHT, shadow = true } },
        } },
        --- v1: built WITH its button, cleared by the func while the choice is not valid
        --- (an element only becomes clickable if built with a button, dump/engine/ui.lua:391).
        picker_button('Confirm', 0.5, 0.75, G.C.UI.BACKGROUND_INACTIVE, 'ntgbb_picker_confirm', 'ntgbb_picker_can_confirm'),
        picker_button(localize('b_back'), 0.45, 0.6, G.C.ORANGE, 'ntgbb_picker_back', nil),
    } }
    local body
    if P.spec.kind == 'hand' then
        body = hand_body()
    elseif P.spec.kind == 'serpent' then
        body = serpent_body()
    else
        body = { n = G.UIT.O, config = { id = 'ntgbb_picker_body', object = UIBox {
            definition = picker_body(), config = { offset = { x = 0, y = 0 }, align = 'cm' },
        } } }
    end
    return create_UIBox_generic_options({
        no_back = true,
        outline_colour = BOSS_RED,
        contents = {
            { n = G.UIT.R, config = { align = 'cm' }, nodes = {
                info,
                { n = G.UIT.B, config = { w = 0.2, h = 0.1 } },
                { n = G.UIT.C, config = { align = 'cm' }, nodes = { body } },
            } },
        },
    })
end

--- The queued entry of the bounty pack now open (still queue[1] until it is taken).
local function open_entry()
    local st = G.GAME and G.GAME.ntgbb
    local e = st and st.queue and st.queue[1]
    if e and BB.open and not BB.open.kind and e.boss == BB.open.blind then return e end
end

--- The Serpent's three cards are rolled once, when the boss dies (or when a test
--- grant queues it), and saved in the queue entry, so Back and a quit never re-roll
--- them (verify_B, Serpent c). Random rank and suit from the deck pool.
local function roll_serpent()
    local t = {}
    for i = 1, 3 do
        local _, key = pseudorandom_element(G.P_CARDS, pseudoseed('ntgbb_serp'))
        t[#t + 1] = key
    end
    return t
end

function BB.open_picker(card, spec)
    BB.picker = { card = card, spec = spec, selected = {}, count = 0, page = 1, enh = {}, fronts = {} }
    if spec.kind == 'serpent' then
        local e = open_entry()
        if e then
            e.data = e.data or {}
            if not (type(e.data.fronts) == 'table' and e.data.fronts[1]) then e.data.fronts = roll_serpent() end
            for _, fk in ipairs(e.data.fronts) do
                if G.P_CARDS[fk] then BB.picker.fronts[#BB.picker.fronts + 1] = fk end
            end
            --- A saved card that no longer exists (a removed rank or suit mod) would leave
            --- a screen that can never confirm: roll again and keep the new roll.
            if #BB.picker.fronts == 0 then
                e.data.fronts = roll_serpent()
                for _, fk in ipairs(e.data.fronts) do BB.picker.fronts[#BB.picker.fronts + 1] = fk end
            end
        end
    end
    picker_status()
    G.SETTINGS.paused = true
    --- As View Deck does (smods/src/overrides.lua:908); closing clears it
    --- (dump/functions/button_callbacks.lua:1385).
    G.VIEWING_DECK = true
    G.FUNCS.overlay_menu { definition = picker_definition(), config = { no_esc = true } }
    log('Picker opened: ' .. spec.title)
end

G.FUNCS.ntgbb_picker_page = function(args)
    local P = BB.picker
    if not (P and args and args.to_key) then return end
    P.page = args.to_key
    local holder = G.OVERLAY_MENU and G.OVERLAY_MENU:get_UIE_by_ID('ntgbb_picker_body')
    if not holder then return end
    if holder.config.object then holder.config.object:remove() end
    holder.config.object = UIBox {
        definition = picker_body(), config = { offset = { x = 0, y = 0 }, align = 'cm', parent = holder },
    }
    holder.UIBox:recalculate()
end

G.FUNCS.ntgbb_picker_can_confirm = function(e)
    if picker_valid(BB.picker) then
        e.config.colour = BOSS_RED
        e.config.button = 'ntgbb_picker_confirm'
    else
        e.config.colour = G.C.UI.BACKGROUND_INACTIVE
        e.config.button = nil
    end
end

G.FUNCS.ntgbb_picker_back = function(e)
    BB.picker = nil
    G.FUNCS.exit_overlay_menu()
    log('Picker: Back')
end

--- Confirm: read the choice (deck picks off the ORIGINAL cards), close the screen
--- (which unpauses), then use the bounty exactly as its Use button would have.
G.FUNCS.ntgbb_picker_confirm = function(e)
    local P = BB.picker
    if not picker_valid(P) then return end
    local picked = { card = P.card }
    if P.spec.kind == 'deck' then
        picked.cards = {}
        for _, c in ipairs(G.playing_cards) do
            if P.selected[c] then picked.cards[#picked.cards + 1] = c end
        end
    elseif P.spec.kind == 'hand' then
        picked.hand = P.hand
    elseif P.spec.kind == 'serpent' then
        picked.fronts, picked.enh = {}, {}
        for i, fk in ipairs(P.fronts) do picked.fronts[i] = fk; picked.enh[i] = P.enh[i] end
    end
    local card = P.card
    BB.picker = nil
    G.FUNCS.exit_overlay_menu()
    if not (card and G.pack_cards and card.area == G.pack_cards) then
        log('Picker: the bounty card is gone, nothing applied')
        return
    end
    BB.picked = picked
    G.FUNCS.use_card({ config = { ref_table = card } })
end

--- The choice Confirm handed to this card's use(). Cleared on read (v1).
local function take_pick(card)
    local p = BB.picked
    BB.picked = nil
    if p and p.card == card then return p end
end

local function take_picks(card)
    local p = take_pick(card)
    local alive = {}
    if not (p and p.cards) then return alive end
    for _, c in ipairs(p.cards) do
        if not c.removed then
            for _, pc in ipairs(G.playing_cards) do
                if pc == c then alive[#alive + 1] = c; break end
            end
        end
    end
    return alive
end

local function describe_cards(cards)
    local names = {}
    for i, c in ipairs(cards) do names[i] = tostring(c.base and c.base.value) .. ' of ' .. tostring(c.base and c.base.suit) end
    return table.concat(names, ', ')
end

--- v1 (wrap_use_card, v1:1374-1390): Use on a picker bounty in the pack opens its
--- screen. Wrapped at the first run start, after every mod has loaded.
function BB.wrap_use_card()
    if BB.use_card_wrapped then return end
    BB.use_card_wrapped = true
    local ref_use_card = G.FUNCS.use_card
    G.FUNCS.use_card = function(e, mute, nosave)
        local card = e and e.config and e.config.ref_table
        local spec = card and card.config and card.config.center and PICKERS[card.config.center.key]
        if spec and G.pack_cards and card.area == G.pack_cards and not (BB.picked and BB.picked.card == card) then
            --- The Use button is one-press; hand it back for after Back.
            e.disable_button = nil
            BB.open_picker(card, spec)
            return
        end
        return ref_use_card(e, mute, nosave)
    end
end

local PICKER_CAN_USE = {
    deck = function() return G.playing_cards and G.playing_cards[1] and true or false end,
    hand = function() return G.handlist and G.GAME and G.GAME.hands and true or false end,
    serpent = function() return true end,
}

local function picker_bounty(def)
    def.picker.kind = def.picker.kind or 'deck'
    PICKERS['c_ntgbb_' .. def.key] = def.picker
    local can = PICKER_CAN_USE[def.picker.kind]
    def.can_use = function(self, card) return can() end
    bounty(def)
end

--- v1 #13 (The Hanged Man's rule through SMODS.destroy_cards, which marks Glass as
--- shattered before the Jokers hear about it, smods/src/utils.lua:2772), on up to 2
--- cards from the whole deck.
picker_bounty {
    key = 'hook', blind = 'bl_hook', boss = 'The Hook', pos = { x = 0, y = 0 },
    text = {
        'Choose up to {C:attention}2{} cards,',
        'destroy them',
        '{C:inactive}(Use opens your deck){}',
    },
    picker = { min = 1, max = 2, title = 'The Hook', line1 = 'Choose up to 2 cards', line2 = 'to destroy' },
    use = function(self, card)
        local picks = take_picks(card)
        if not picks[1] then log('The Hook bounty: nothing picked'); return end
        log('The Hook bounty: destroyed ' .. describe_cards(picks))
        for i, c in ipairs(picks) do
            if c.area ~= G.play then draw_card(c.area, G.play, i * 100 / #picks, 'up', nil, c, 0.08) end
        end
        G.E_MANAGER:add_event(Event({ trigger = 'after', delay = 0.6, func = function()
            play_sound('tarot1')
            card:juice_up(0.3, 0.5)
            SMODS.destroy_cards(picks, nil, true)
            --- v1: a card something protects goes back to the deck, never left in play.
            for _, c in ipairs(picks) do
                if not c.getting_sliced and c.area == G.play then draw_card(G.play, G.deck, 50, 'up', nil, c) end
            end
            return true
        end }))
        delay(0.6)
    end,
}

--- Doubles the hand's CURRENT chips and Mult, levels included: the Flint's own halving
--- in reverse (dump/blind.lua:552). SMODS.upgrade_poker_hands with a function shows it in
--- the HUD like a Planet and tells the Jokers (smods/src/utils.lua:3636-3730). Nothing
--- recomputes a hand from its base later, so it lasts (verify_B, Flint b).
--- v0.3.1 (Nick, 19 Oct): the level number doubles too (level_up = the current level,
--- utils.lua:3710-3712, which only adds to .level; the doubling func ignores it). The
--- level is a label here: a doubled level 10 holds twice level 5's values, not a natural
--- level 10's. Only The Arm reads the number (dump/blind.lua:593, level > 1).
picker_bounty {
    key = 'flint', blind = 'bl_flint', boss = 'The Flint', pos = { x = 2, y = 2 },
    text = {
        'Choose a poker hand,',
        'double its level and',
        'current {C:chips}Chips{} and {C:mult}Mult{}',
        '{C:inactive}(Use opens your poker hands){}',
    },
    picker = { kind = 'hand', title = 'The Flint', line1 = 'Choose a poker hand', line2 = 'to double its level, Chips and Mult' },
    use = function(self, card)
        local pick = take_pick(card)
        local hand = pick and pick.hand
        if not (hand and G.GAME.hands[hand]) then log('The Flint bounty: nothing picked'); return end
        local h = G.GAME.hands[hand]
        local lv = h.level or 1
        log('The Flint bounty: ' .. hand .. ' level ' .. lv .. ', ' .. tostring(h.chips) .. ' X ' .. tostring(h.mult) .. ' doubled')
        SMODS.upgrade_poker_hands({ hands = hand, func = function(v) return v * 2 end, level_up = lv, from = card })
    end,
}

--- create_playing_card into the play area, Jokers told (Hologram), then into the deck,
--- the way Marble Joker adds a card (dump/card.lua:3006-3016; verify_B, Serpent a).
picker_bounty {
    key = 'serpent', blind = 'bl_serpent', boss = 'The Serpent', pos = { x = 0, y = 3 },
    text = {
        'Add {C:attention}3{} cards to your deck,',
        'you choose each one\'s',
        '{C:attention}Enhancement{}',
        '{C:inactive}(Random rank and suit){}',
    },
    picker = { kind = 'serpent', title = 'The Serpent', line1 = 'Choose an Enhancement', line2 = 'for each new card' },
    use = function(self, card)
        local pick = take_pick(card)
        if not (pick and pick.fronts and pick.fronts[1]) then log('The Serpent bounty: nothing picked'); return end
        local new_cards = {}
        --- Created in an event, after the bounty card's juice, as Cerulean Bell and Marble do.
        G.E_MANAGER:add_event(Event({ trigger = 'after', delay = 0.4, func = function()
            play_sound('tarot1')
            card:juice_up(0.3, 0.5)
            for i, fk in ipairs(pick.fronts) do
                local enh = pick.enh[i]
                if G.P_CARDS[fk] and G.P_CENTERS[enh] then
                    local c = create_playing_card({ front = G.P_CARDS[fk], center = G.P_CENTERS[enh] }, G.play, nil, i > 1, { G.C.SECONDARY_SET.Enhanced })
                    new_cards[#new_cards + 1] = c
                end
            end
            log('The Serpent bounty: added ' .. describe_cards(new_cards) .. ' (' .. table.concat(pick.enh, ', ') .. ')')
            playing_card_joker_effects(new_cards)
            return true
        end }))
        delay(0.8)
        G.E_MANAGER:add_event(Event({ func = function()
            for i, c in ipairs(new_cards) do
                if c.area == G.play then draw_card(G.play, G.deck, i * 100 / #new_cards, 'up', nil, c, 0.08) end
            end
            return true
        end }))
    end,
}

--- v1 #14: Cryptid (dump/card.lua:1527-1545) with three copies, picked from the whole
--- deck. copy_card keeps enhancement, seal and edition (verify_B, Bell a).
picker_bounty {
    key = 'bell', blind = 'bl_final_bell', boss = 'Cerulean Bell', pos = { x = 3, y = 3 },
    text = {
        'Choose a card,',
        'make {C:attention}3{} copies of it',
        '{C:inactive}(Use opens your deck){}',
    },
    picker = { min = 1, max = 1, title = 'Cerulean Bell', line1 = 'Choose a card', line2 = 'to make 3 copies of' },
    use = function(self, card)
        local orig = take_picks(card)[1]
        if not orig then log('Cerulean Bell bounty: nothing picked'); return end
        log('Cerulean Bell bounty: 3 copies of ' .. describe_cards({ orig }))
        if orig.area ~= G.play then draw_card(orig.area, G.play, 50, 'up', nil, orig, 0.1) end
        local shown = { orig }
        G.E_MANAGER:add_event(Event({ trigger = 'after', delay = 0.4, func = function()
            play_sound('tarot1')
            card:juice_up(0.3, 0.5)
            local new_cards = {}
            for i = 1, 3 do
                G.playing_card = (G.playing_card and G.playing_card + 1) or 1
                local c = copy_card(orig, nil, nil, G.playing_card)
                c:add_to_deck()
                table.insert(G.playing_cards, c)
                G.play:emplace(c)
                c:start_materialize(nil, i > 1)
                new_cards[#new_cards + 1] = c
                shown[#shown + 1] = c
            end
            playing_card_joker_effects(new_cards)
            return true
        end }))
        delay(0.8)
        G.E_MANAGER:add_event(Event({ func = function()
            for i, c in ipairs(shown) do
                if c.area == G.play then draw_card(G.play, G.deck, i * 100 / #shown, 'up', nil, c, 0.08) end
            end
            return true
        end }))
    end,
}

--- Amber Acorn and Crimson Heart act on the Joker you highlight while the pack is
--- open (v1 #8 and #10). Clicking a pack card never unhighlights it; Use greys out
--- while nothing valid is highlighted (dump/functions/button_callbacks.lua:2117).
local function highlighted_joker()
    local j = G.jokers and G.jokers.highlighted and G.jokers.highlighted[1]
    if j and j.area == G.jokers and not j.removed and not j.getting_sliced then return j end
end

--- v1 #10: Ankh's copy lines without destroying anything. The copy is never Negative
--- (copy_card's strip_edition also gives the slot back, common_events.lua:2522), so it
--- needs room like any new Joker. It keeps the original's stickers and current values.
bounty {
    key = 'acorn', blind = 'bl_final_acorn', boss = 'Amber Acorn', pos = { x = 2, y = 3 },
    text = {
        'Choose a Joker,',
        'duplicate it',
        '{C:inactive}(Highlight a Joker, then Use.{}',
        '{C:inactive}Needs room. The copy{}',
        '{C:inactive}is never Negative){}',
    },
    can_use = function(self, card)
        return highlighted_joker() and #G.jokers.cards < G.jokers.config.card_limit and true or false
    end,
    use = function(self, card)
        local target = highlighted_joker()
        if not target then return end
        log('Amber Acorn bounty: duplicated ' .. tostring(target.config.center.key))
        juice(card)
        G.E_MANAGER:add_event(Event({ trigger = 'after', delay = 0.2, func = function()
            if target.area ~= G.jokers then return true end
            local copy = copy_card(target, nil, nil, nil, target.edition and target.edition.negative)
            copy:start_materialize()
            copy:add_to_deck()
            if copy.edition and copy.edition.negative then copy:set_edition(nil, true) end
            G.jokers:emplace(copy)
            return true
        end }))
        delay(0.6)
    end,
}

--- v1 #8: Ectoplasm's edition line without its hand size cost. smods' set_edition
--- takes the old edition's slot back first (overrides.lua:2066), so it replaces any
--- edition cleanly. An already-Negative Joker greys Use out.
bounty {
    key = 'heart', blind = 'bl_final_heart', boss = 'Crimson Heart', pos = { x = 4, y = 3 },
    text = {
        'Choose a Joker,',
        'make it {C:dark_edition}Negative{}',
        '{C:inactive}(Highlight a Joker, then Use.{}',
        '{C:inactive}Replaces its edition){}',
    },
    loc_vars = function(self, info_queue, card)
        info_queue[#info_queue + 1] = G.P_CENTERS.e_negative
        return {}
    end,
    can_use = function(self, card)
        local j = highlighted_joker()
        return j and not (j.edition and j.edition.negative) and true or false
    end,
    use = function(self, card)
        local target = highlighted_joker()
        if not target then return end
        log('Crimson Heart bounty: ' .. tostring(target.config.center.key) .. ' made Negative')
        G.E_MANAGER:add_event(Event({ trigger = 'after', delay = 0.4, func = function()
            if target.area == G.jokers then
                target:set_edition({ negative = true }, true)
                check_for_unlock({ type = 'have_edition' })
            end
            card:juice_up(0.3, 0.5)
            return true
        end }))
        delay(0.6)
    end,
}

--- BB.order in the plan's table order (Hook first), which the atlas follows row by row,
--- for the Run Info tab and the Test mode list.
BB.pos = BB.pos or {}
table.sort(BB.order, function(a, b) return (BB.pos[a] or 99) < (BB.pos[b] or 99) end)

----------------------------------------------------------------------
-- THE BOUNTY PACK. One card, the boss's own. Never in a shop (in_pool false,
-- honoured by the running get_pack, smods/src/overrides.lua:2444).
----------------------------------------------------------------------
local function boss_colour(blind_key)
    local b = blind_key and G.P_BLINDS[blind_key]
    return (b and b.boss_colour) or BOSS_RED
end

SMODS.Booster {
    key = 'bounty',
    kind = 'BossBounty',
    name = 'Boss Bounty Pack',
    atlas = 'bounties',
    pos = { x = 0, y = 4 },
    config = { extra = 1, choose = 1 },
    cost = 0,
    weight = 0,
    unlocked = true,
    discovered = true,
    no_collection = true,
    draw_hand = false,
    loc_txt = { name = 'Boss Bounty', text = { 'Your bounty for', 'beating the boss' }, group_name = 'Boss Bounty' },
    in_pool = function(self, args) return false end,
    create_card = function(self, card, i)
        return {
            key = (BB.open and BB.open.center) or BB.order[1],
            area = G.pack_cards,
            skip_materialize = true,
            no_edition = true,
        }
    end,
    ease_background_colour = function(self)
        local col = boss_colour(BB.open and BB.open.blind)
        ease_colour(G.C.DYN_UI.MAIN, col)
        ease_background_colour({ new_colour = col, special_colour = G.C.BLACK, contrast = 2 })
    end,
    particles = function(self)
        G.booster_pack_sparkles = Particles(1, 1, 0, 0, {
            timer = 0.015, scale = 0.2, initialize = true, lifespan = 1, speed = 1.1, padding = -1,
            attach = G.ROOM_ATTACH, colours = { G.C.WHITE, BOSS_RED, boss_colour(BB.open and BB.open.blind) }, fill = true,
        })
        G.booster_pack_sparkles.fade_alpha = 1
        G.booster_pack_sparkles:fade(1, 0)
    end,
}

function BB.enqueue(blind_key, data, test)
    local center = BB.by_blind[blind_key]
    if not center then
        log('Beaten ' .. tostring(blind_key) .. ': no bounty for this boss, nothing queued')
        return
    end
    data = data or {}
    if blind_key == 'bl_serpent' and not (type(data.fronts) == 'table' and data.fronts[1]) then
        data.fronts = roll_serpent()
        log('The Serpent rolled: ' .. table.concat(data.fronts, ', '))
    end
    local st = run_state()
    st.queue[#st.queue + 1] = { boss = blind_key, data = data, test = test or nil }
    st.count[blind_key] = (st.count[blind_key] or 0) + 1
    BB.saved = false
    log('Bounty queued' .. (test and ' (test)' or '') .. ': ' .. BB.label[center] .. ' (#' .. st.count[blind_key] .. ' this run)')
end

----------------------------------------------------------------------
-- Opening (v1). Exactly the Charm Tag's steps, with nosave = true on use_card.
----------------------------------------------------------------------
local function open_booster(center_key, size)
    local card = Card(G.play.T.x + G.play.T.w / 2 - G.CARD_W * 1.27 / 2,
        G.play.T.y + G.play.T.h / 2 - G.CARD_H * 1.27 / 2, G.CARD_W * 1.27, G.CARD_H * 1.27,
        G.P_CARDS.empty, G.P_CENTERS[center_key], { bypass_discovery_center = true, bypass_discovery_ui = true })
    card.cost = 0
    card.from_tag = true
    if size then card.ability.extra = size end
    -- v1: refuse presses and releases while the shop slides away, so a click that
    -- started before the pack opened can never fire a shop button under it.
    G.CONTROLLER.locks.ntgbb_open = true
    G.E_MANAGER:add_event(Event({
        trigger = 'after', delay = 0.6, blocking = false, blockable = false, no_delete = true,
        func = function() G.CONTROLLER.locks.ntgbb_open = nil; return true end,
    }))
    G.FUNCS.use_card({ config = { ref_table = card } }, nil, true)
    card:start_materialize()
end

local function pack_open()
    return G.booster_pack or (G.pack_cards and not G.pack_cards.REMOVED)
end

local function shop_is_idle()
    return G.STATE == G.STATES.SHOP and G.STATE_COMPLETE
        and G.shop and not G.shop.alignment.offset.py
        and not pack_open()
        and BB.shop_ready and BB.saved
        and not G.SETTINGS.paused
        and not G.CONTROLLER.locked
        and not G.CONTROLLER.is_cursor_down
        and not G.CONTROLLER.locks.toggle_shop
        and not (G.GAME.STOP_USE and G.GAME.STOP_USE > 0)
end

function BB.pending()
    local st = G.GAME and G.GAME.ntgbb
    return cfg.enabled and not BB.open and st and st.queue and st.queue[1] and true or false
end

local function ready_before_shop()
    return G.STATE == G.STATES.SHOP and not G.STATE_COMPLETE
        and not G.shop
        and not pack_open()
        and not G.SETTINGS.paused
        and not G.CONTROLLER.locked
        and not G.CONTROLLER.is_cursor_down
        and not (G.GAME.STOP_USE and G.GAME.STOP_USE > 0)
end

--- The House's and The Fish's packs: the game's own Mega packs, opened the way a
--- Tag opens one. Size left alone, so booster modifiers apply as on a bought pack.
local SUBPACKS = { standard = 'p_standard_mega_1', arcana = 'p_arcana_mega_1' }

function BB.open_next()
    local st = run_state()
    local entry = st.queue[1]
    if not entry then return false end
    if entry.kind then
        local key = SUBPACKS[entry.kind]
        if not (key and G.P_CENTERS[key]) then
            table.remove(st.queue, 1); BB.saved = false
            log('Dropped a pack that cannot open: ' .. tostring(entry.kind))
            return false
        end
        BB.open = { kind = entry.kind }
        log('Opening ' .. key)
        open_booster(key)
        return true
    end
    local center = BB.by_blind[entry.boss]
    if not (center and G.P_CENTERS[center]) then
        table.remove(st.queue, 1); BB.saved = false
        log('Dropped a queued bounty with no card: ' .. tostring(entry.boss))
        return false
    end
    BB.open = { blind = entry.boss, center = center, resolved = false }
    log('Opening bounty: ' .. BB.label[center])
    open_booster('p_ntgbb_bounty', 1 - ((G.GAME.modifiers or {}).booster_size_mod or 0))
    return true
end

function BB.try_open()
    if BB.pending() and shop_is_idle() then BB.open_next() end
end

--- Called by the bounty's use(). Returns the queue entry, so use() can read the data
--- captured when the boss died.
function BB.take(center_key)
    if not (BB.open and not BB.open.kind and not BB.open.resolved) then return nil end
    BB.open.resolved = true
    local st = run_state()
    local entry = table.remove(st.queue, 1)
    BB.saved = false
    st.taken[center_key] = (st.taken[center_key] or 0) + 1
    log('Taken: ' .. (BB.label[center_key] or center_key) .. ' bounty (x' .. st.taken[center_key] .. ' this run)')
    return entry
end

local ref_end_consumeable = G.FUNCS.end_consumeable
G.FUNCS.end_consumeable = function(e, delayfac)
    if BB.open then
        local st = run_state()
        if BB.open.kind then
            table.remove(st.queue, 1); BB.saved = false
            log('Pack closed: ' .. BB.open.kind)
        elseif not BB.open.resolved then
            table.remove(st.queue, 1); BB.saved = false
            log('Skipped: ' .. (BB.label[BB.open.center] or '?') .. ' bounty')
        end
        BB.open = nil
    end
    return ref_end_consumeable(e, delayfac)
end

----------------------------------------------------------------------
-- The Cash Out button when a bounty is waiting: boss red, "+ Bounty" (v1's copy of
-- add_round_eval_row's 'bottom' branch, dump/functions/common_events.lua:1296-1325).
----------------------------------------------------------------------
local ref_add_round_eval_row = add_round_eval_row
function add_round_eval_row(config)
    if not (config and config.name == 'bottom' and BB.pending()) then
        return ref_add_round_eval_row(config)
    end
    local scale = 0.9
    delay(0.4)
    G.E_MANAGER:add_event(Event({
        trigger = 'before', delay = 0.5,
        func = function()
            UIBox {
                definition = { n = G.UIT.ROOT, config = { align = 'cm', colour = G.C.CLEAR }, nodes = {
                    { n = G.UIT.R, config = { id = 'cash_out_button', align = 'cm', padding = 0.1, minw = 7, r = 0.15,
                        colour = BOSS_RED, shadow = true, hover = true, one_press = true, button = 'cash_out',
                        focus_args = { snap_to = true } }, nodes = {
                        { n = G.UIT.C, config = { align = 'cm' }, nodes = {
                            { n = G.UIT.R, config = { align = 'cm' }, nodes = {
                                { n = G.UIT.T, config = { text = localize('b_cash_out') .. ': ', scale = 1, colour = G.C.UI.TEXT_LIGHT, shadow = true } },
                                { n = G.UIT.T, config = { text = localize('$') .. format_ui_value(config.dollars), scale = 1.2 * scale, colour = G.C.WHITE, shadow = true, juice = true } },
                            } },
                            { n = G.UIT.R, config = { align = 'cm' }, nodes = {
                                { n = G.UIT.T, config = { text = '+ Bounty', scale = 0.45, colour = G.C.WHITE, shadow = true } },
                            } },
                        } },
                    } },
                } },
                config = { align = 'tmi', offset = { x = 0, y = 0.25 }, major = G.round_eval },
            }
            G.GAME.current_round.dollars = config.dollars
            play_sound('coin6', config.pitch or 1)
            G.VIBRATION = G.VIBRATION + 1
            return true
        end,
    }))
end

----------------------------------------------------------------------
-- Calculate. Steamodded calls a mod's calculate once per context with main_eval set
-- (smods/src/utils.lua:2022-2024); per-card repeats carry individual or repetition.
----------------------------------------------------------------------
local function blind_key()
    local b = G.GAME and G.GAME.blind
    return b and b.config and b.config.blind and b.config.blind.key
end

THIS_MOD.calculate = function(self, context)
    if not cfg.enabled then return end
    if context.starting_shop then
        BB.shop_ready = true   -- a fresh shop is built and filled (dump/game.lua:3352)
        return
    end
    if not context.main_eval or context.individual or context.repetition then return end
    local st = run_state()

    if context.setting_blind then
        --- A new blind is being played (not called on a skip, dump/functions/button_callbacks.lua:2817).
        st.arm_active, st.arm_pending = st.arm_pending, 0
        st.tooth_taken = 0
        for _, c in ipairs(G.playing_cards or {}) do c.ability.ntgbb_pillar = nil end
        if st.arm_active > 0 then log('The Arm bounty active: +' .. st.arm_active .. ' level per hand this blind') end

    elseif context.before then
        --- Fires only for hands the blind does not debuff (dump/functions/state_events.lua:633):
        --- a dead hand earns no level (Nick, 16 Oct). Scoring reads the hand's values
        --- after this context (state_events.lua:662), so the new level scores now.
        if st.arm_active > 0 and context.scoring_name and G.GAME.hands[context.scoring_name] then
            level_up_hand(nil, context.scoring_name, nil, st.arm_active)
        end

    elseif context.after then
        --- Flagged even when Chicot or Luchador disabled it: the boss still pays (decision 7).
        if blind_key() == 'bl_pillar' then
            for _, c in ipairs(context.full_hand or {}) do c.ability.ntgbb_pillar = true end
        end

    elseif context.press_play then
        --- The Tooth charges $1 per played card in an event (dump/blind.lua:532-541); this
        --- event runs after it, with the same cards in play (verify_B).
        if blind_key() == 'bl_tooth' and not G.GAME.blind.disabled then
            G.E_MANAGER:add_event(Event({ func = function()
                local s = run_state()
                s.tooth_taken = s.tooth_taken + #G.play.cards
                log('The Tooth took $' .. #G.play.cards .. ' (total $' .. s.tooth_taken .. ')')
                return true
            end }))
        end

    elseif context.end_of_round then
        if context.beat_boss then
            local key = blind_key()
            local data = {}
            if key == 'bl_mouth' then
                data.hand = G.GAME.blind.only_hand or context.scoring_name
            elseif key == 'bl_tooth' then
                data.tooth = st.tooth_taken
            end
            if context.game_over then
                --- end_of_round also fires when the boss kills you (dump/functions/state_events.lua:96-107);
                --- Mr. Bones can still save the run in this same pass, and the game only settles it
                --- right after (SMODS.saved, :108, then G.STATE = GAME_OVER, :114-115). So decide in an
                --- event that runs once that has happened: saved pays (decision 3), a real loss pays nothing.
                G.E_MANAGER:add_event(Event({ func = function()
                    if G.STATE ~= G.STATES.GAME_OVER then
                        log('Beaten ' .. tostring(key) .. ' (saved from a loss)')
                        BB.enqueue(key, data)
                    else
                        log('Lost to ' .. tostring(key) .. ': no bounty')
                    end
                    return true
                end }))
            else
                log('Beaten ' .. tostring(key))
                BB.enqueue(key, data)
            end
        end
        st.arm_active = 0
    end
end

----------------------------------------------------------------------
-- Shop flow (v1, unchanged in substance).
----------------------------------------------------------------------
local ref_update_shop = Game.update_shop
function Game:update_shop(dt)
    if BB.deferred_shop and BB.saved and not BB.open and not pack_open() then
        BB.deferred_shop = false
        G.STATE_COMPLETE = false
    end
    local restoring = G.load_shop_jokers or G.load_shop_vouchers or G.load_shop_booster
    if not G.STATE_COMPLETE and not G.shop and not restoring and BB.pending() then
        BB.shop_ready = false
        if ready_before_shop() and BB.open_next() then
            BB.deferred_shop = true
        end
        return
    end
    if not G.STATE_COMPLETE then
        BB.shop_ready = false
        BB.shop_loading = (G.load_shop_jokers or G.load_shop_vouchers or G.load_shop_booster) and true or false
        if not BB.shop_loading then BB.saved = false end
    end
    local ret = ref_update_shop(self, dt)
    if BB.shop_loading and not (G.load_shop_jokers or G.load_shop_vouchers or G.load_shop_booster) then
        BB.shop_loading = false
        BB.shop_ready = true
    end
    BB.try_open()
    return ret
end

local ref_save_run = save_run
function save_run(...)
    local ret = ref_save_run(...)
    if G.STATE == G.STATES.SHOP then BB.saved = true end
    return ret
end

----------------------------------------------------------------------
-- Wraps for single bounties.
----------------------------------------------------------------------

--- The Wall: round the target, or the shown number can be up to a chip easier than
--- the real check (the display rounds, the win check is exact; verify_A).
local ref_set_blind = Blind.set_blind
function Blind:set_blind(blind, reset, silent)
    local ret = ref_set_blind(self, blind, reset, silent)
    local st = G.GAME and G.GAME.ntgbb
    if blind and st and (st.wall or 0) > 0 and type(self.chips) == 'number' and self.chips > 0 then
        self.chips = math.floor(self.chips + 0.5)
        self.chip_text = number_format(self.chips)
    end
    return ret
end

--- Chicot / Luchador halve The Wall and third Violet Vessel (dump/blind.lua:418-430);
--- after a Wall bounty that can leave half a chip, so round again.
local ref_disable = Blind.disable
function Blind:disable(...)
    local ret = ref_disable(self, ...)
    local st = G.GAME and G.GAME.ntgbb
    if st and (st.wall or 0) > 0 and type(self.chips) == 'number' and self.chips ~= math.floor(self.chips) then
        self.chips = math.floor(self.chips + 0.5)
        self.chip_text = number_format(self.chips)
    end
    return ret
end

--- The Ox: Seed Money and Money Tree set the cap in an event; this queues the bonus
--- after it. self is nil for a deck's starting voucher (better_calc.toml:1533).
local ref_apply_to_run = Card.apply_to_run
function Card:apply_to_run(center)
    local ret = ref_apply_to_run(self, center)
    local name = (center and center.name) or (self and self.ability and self.ability.name)
    local st = G.GAME and G.GAME.ntgbb
    if (name == 'Seed Money' or name == 'Money Tree') and st and (st.interest_bonus or 0) > 0 then
        local bonus = st.interest_bonus
        G.E_MANAGER:add_event(Event({ func = function()
            G.GAME.interest_cap = (G.GAME.interest_cap or 25) + bonus
            log('The Ox bonus re-added after ' .. name .. ': cap ' .. G.GAME.interest_cap)
            return true
        end }))
    end
    return ret
end

--- Violet Vessel: the mark never travels with a copy (Perkeo calls this global each
--- shop, dump/card.lua:2811-2818; copy_card deep-copies ability).
local ref_copy_card = copy_card
function copy_card(...)
    local c = ref_copy_card(...)
    if c and c.ability then c.ability.ntgbb_vessel = nil end
    return c
end

local function is_vessel_soul(card)
    return card and card.config and card.config.center and card.config.center.key == 'c_soul'
        and card.ability and card.ability.ntgbb_vessel
end

--- The Soul is greyed with a full Joker row (dump/card.lua:1883-1888). The Vessel's
--- Soul repeats the generic guards (dump/card.lua:1849-1853) and skips the slot check.
local ref_can_use = Card.can_use_consumeable
function Card:can_use_consumeable(any_state, skip_check)
    if is_vessel_soul(self) then
        if not skip_check and ((G.play and #G.play.cards > 0) or G.CONTROLLER.locked
            or (G.GAME.STOP_USE and G.GAME.STOP_USE > 0)) then return false end
        if any_state or (G.STATE ~= G.STATES.HAND_PLAYED and G.STATE ~= G.STATES.DRAW_TO_HAND and G.STATE ~= G.STATES.PLAY_TAROT) then
            return true
        end
        return false
    end
    return ref_can_use(self, any_state, skip_check)
end

--- The Soul's own use (dump/card.lua:1737-1746), with the Legendary made Negative.
local ref_use_consumeable = Card.use_consumeable
function Card:use_consumeable(area, copier)
    if is_vessel_soul(self) and not self.debuff then
        stop_use()
        if not copier then set_consumeable_usage(self) end
        local used = copier or self
        G.E_MANAGER:add_event(Event({ trigger = 'after', delay = 0.4, func = function()
            play_sound('timpani')
            local j = create_card('Joker', G.jokers, true, nil, nil, nil, nil, 'sou')
            j:set_edition({ negative = true }, true)
            j:add_to_deck()
            G.jokers:emplace(j)
            check_for_unlock({ type = 'spawn_legendary' })
            used:juice_up(0.3, 0.5)
            log('Violet Vessel Soul: ' .. tostring(j.config.center.key) .. ', Negative')
            return true
        end }))
        delay(0.6)
        return
    end
    return ref_use_consumeable(self, area, copier)
end

----------------------------------------------------------------------
-- RUN INFO: a Bounties tab after Vouchers (Nick, 17 Oct). Every bounty taken this run
-- shows once, in the plan's table order, with how many times it was taken. Skipped
-- packs do not count. Built like the Vouchers tab (dump/functions/UI_definitions.lua:3621):
-- display cards in their own areas; hovering one shows its text.
--
-- The tab is added to the list while Run Info builds it (G.UIDEF.run_info calls
-- create_tabs, UI_definitions.lua:3305-3327), instead of replacing Run Info, so another
-- mod's own Run Info tab still shows.
----------------------------------------------------------------------
local function bounties_tab()
    local st = G.GAME and G.GAME.ntgbb
    local taken = (st and st.taken) or {}
    local list, total = {}, 0
    for _, key in ipairs(BB.order) do
        local n = taken[key] or 0
        if n > 0 and G.P_CENTERS[key] then
            list[#list + 1] = { key = key, n = n }
            total = total + n
        end
    end
    if not list[1] then
        return { n = G.UIT.ROOT, config = { align = 'cm', colour = G.C.CLEAR, padding = 0.2, minh = 4 }, nodes = {
            { n = G.UIT.T, config = { text = 'No bounties yet', scale = 0.6, colour = G.C.UI.TEXT_LIGHT, shadow = true } },
        } }
    end
    local per_row = 7
    local nrows = math.ceil(#list / per_row)
    local k = (nrows <= 2 and 0.9) or (nrows == 3 and 0.72) or 0.58
    local rows, row = {}, nil
    for i, item in ipairs(list) do
        if (i - 1) % per_row == 0 then
            row = { n = G.UIT.R, config = { align = 'cm', padding = 0.04, no_fill = true }, nodes = {} }
            rows[#rows + 1] = row
        end
        local area = CardArea(G.ROOM.T.x + 0.2 * G.ROOM.T.w / 2, G.ROOM.T.h, G.CARD_W * k, G.CARD_H * k,
            { card_limit = 1, type = 'title', highlight_limit = 0, card_w = G.CARD_W * k })   -- card_w centres a scaled card (dump/cardarea.lua:507)
        local card = Card(area.T.x + area.T.w / 2, area.T.y, G.CARD_W * k, G.CARD_H * k, nil, G.P_CENTERS[item.key],
            { bypass_discovery_center = true, bypass_discovery_ui = true, bypass_lock = true })
        card:start_materialize(nil, i > 1)
        area:emplace(card)
        row.nodes[#row.nodes + 1] = { n = G.UIT.C, config = { align = 'cm', padding = 0.03, no_fill = true }, nodes = {
            { n = G.UIT.R, config = { align = 'cm' }, nodes = { { n = G.UIT.O, config = { object = area } } } },
            { n = G.UIT.R, config = { align = 'cm', padding = 0.02, minw = G.CARD_W * k }, nodes = {
                { n = G.UIT.C, config = { align = 'cm', r = 0.08, padding = 0.04, minw = 0.7, colour = BOSS_RED }, nodes = {
                    { n = G.UIT.T, config = { text = 'x' .. item.n, scale = 0.4, colour = G.C.WHITE, shadow = true } },
                } },
            } },
        } }
    end
    local nodes = {
        { n = G.UIT.R, config = { align = 'cm', padding = 0.05 }, nodes = {
            { n = G.UIT.T, config = { text = total .. (total == 1 and ' bounty' or ' bounties') .. ' taken this run',
                scale = 0.45, colour = G.C.UI.TEXT_LIGHT, shadow = true } },
        } },
    }
    for _, r in ipairs(rows) do nodes[#nodes + 1] = r end
    return { n = G.UIT.ROOT, config = { align = 'cm', colour = G.C.CLEAR, padding = 0.1 }, nodes = nodes }
end
BB.bounties_tab = bounties_tab   -- read by the rig tests

local building_run_info = false
local ref_run_info = G.UIDEF.run_info
function G.UIDEF.run_info(...)
    building_run_info = true
    local ok, ret = pcall(ref_run_info, ...)
    building_run_info = false
    if not ok then error(ret, 0) end
    return ret
end

local ref_create_tabs = create_tabs
function create_tabs(args)
    if building_run_info and cfg.enabled and args and type(args.tabs) == 'table' then
        building_run_info = false
        local tab = { label = 'Bounties', tab_definition_function = bounties_tab }
        local at = #args.tabs + 1
        local vouchers = localize('b_vouchers')
        for i, t in ipairs(args.tabs) do
            if t and t.label == vouchers then at = i + 1 end
        end
        table.insert(args.tabs, at, tab)
    end
    return ref_create_tabs(args)
end

----------------------------------------------------------------------
-- New run or Continue.
----------------------------------------------------------------------
local warned_v1 = false
local ref_start_run = Game.start_run
function Game:start_run(args)
    BB.wrap_use_card()
    BB.open = nil
    BB.picker = nil
    BB.picked = nil
    BB.shop_ready = false
    BB.shop_loading = false
    BB.deferred_shop = false
    local ret = ref_start_run(self, args)
    run_state()
    --- v1: a run saved before this mod was installed has no rate for this card type,
    --- and the shop sums every type's rate with no nil guard.
    G.GAME.bossbounty_rate = G.GAME.bossbounty_rate or 0
    BB.saved = (G.STATE == G.STATES.SHOP)
    local v1 = SMODS.Mods and SMODS.Mods.BossRewards
    if v1 and v1.can_load and v1.config and v1.config.enabled ~= false and not warned_v1 then
        warned_v1 = true
        log('WARNING: BossRewards is also enabled. Both open a pack at Cash Out; turn one off for this run.')
    end
    log('Run ' .. ((args and args.savetext) and 'continued' or 'started') .. ': v' .. tostring(THIS_MOD.version)
        .. ', queue ' .. #G.GAME.ntgbb.queue .. ', test_mode=' .. tostring(cfg.test_mode))
    return ret
end

----------------------------------------------------------------------
-- TEST MODE (off by default). In a shop: Left Ctrl + G queues the chosen boss's
-- bounty; Left Ctrl + H makes the chosen boss the next Boss Blind. Ctrl+B is
-- BossRewards v1's, so it is not used.
----------------------------------------------------------------------
cfg.test_boss = cfg.test_boss or 'bl_manacle'

local function test_list()
    local t = {}
    for _, center in ipairs(BB.order) do t[#t + 1] = BB.blind_of[center] end
    return t
end

local function in_idle_shop()
    return cfg.enabled and cfg.test_mode and G.STAGE == G.STAGES.RUN and G.STATE == G.STATES.SHOP
        and not G.SETTINGS.paused and not BB.open and BB.shop_ready and G.shop
        and not pack_open()
end

SMODS.Keybind {
    key = 'test_grant', key_pressed = 'g', held_keys = { 'lctrl' }, event = 'pressed',
    action = function(self)
        if not in_idle_shop() then return end
        BB.enqueue(cfg.test_boss, {}, true)
        save_run()
    end,
}

SMODS.Keybind {
    key = 'test_force', key_pressed = 'h', held_keys = { 'lctrl' }, event = 'pressed',
    action = function(self)
        if not in_idle_shop() then return end
        --- Read when the blind select is built, and saved (verify_A, 3).
        G.GAME.round_resets.blind_choices.Boss = cfg.test_boss
        log('Test: next boss forced to ' .. cfg.test_boss)
        save_run()
    end,
}

----------------------------------------------------------------------
-- Config tab.
----------------------------------------------------------------------
local function boss_name(k) return (G.P_BLINDS[k] and G.P_BLINDS[k].name) or k end

G.FUNCS.ntgbb_test_boss = function(args)
    local list = test_list()
    cfg.test_boss = list[args.to_key] or cfg.test_boss
end

local function text_row(text, scale)
    return { n = G.UIT.R, config = { align = 'cm', padding = 0.03 },
        nodes = { { n = G.UIT.T, config = { text = text, scale = scale or 0.32, colour = G.C.UI.TEXT_LIGHT } } } }
end

THIS_MOD.config_tab = function()
    local list, names, cur = test_list(), {}, 1
    for i, k in ipairs(list) do
        names[i] = boss_name(k)
        if k == cfg.test_boss then cur = i end
    end
    return {
        n = G.UIT.ROOT, config = { align = 'cm', padding = 0.1, colour = G.C.CLEAR },
        nodes = {
            { n = G.UIT.R, config = { align = 'cm', padding = 0.05 }, nodes = {
                create_toggle({ label = 'Enable Boss Bounties', ref_table = cfg, ref_value = 'enabled' }) } },
            text_row('Every Boss Blind pays its own bounty at Cash Out.'),
            { n = G.UIT.R, config = { align = 'cm', padding = 0.05 }, nodes = {
                create_toggle({ label = 'Test mode', ref_table = cfg, ref_value = 'test_mode' }) } },
            text_row('In a shop: Left Ctrl + G gives this boss\'s bounty,'),
            text_row('Left Ctrl + H makes it the next Boss Blind.'),
            { n = G.UIT.R, config = { align = 'cm', padding = 0.05 }, nodes = {
                create_option_cycle({ label = 'Test boss', options = names, current_option = cur,
                    opt_callback = 'ntgbb_test_boss', w = 4.5, scale = 0.8, colour = BOSS_RED }) } },
        },
    }
end
