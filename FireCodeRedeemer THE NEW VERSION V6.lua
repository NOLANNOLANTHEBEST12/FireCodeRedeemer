--!nocheck
--[[
    FIRE CODE REDEEMER 2.6.0 - Roblox client-side script (Luau) for a script executor.

    What it does
      * Watches announcement text (every TextLabel / TextButton under PlayerGui, plus an
        optional announcement RemoteEvent) for "USE CODE", "NEW CODE", "CODE IS" triggers.
      * Takes ONLY the words after the trigger. Usernames, titles, avatars and decorative
        text are never part of the code.
      * One detection session per text source, so words from different announcements
        are never mixed. Brainrot spawn texts never contain a trigger, so they never
        start a session.
      * Floating panel shows the words as they arrive. Main window is optional.
      * AUTO SUBMIT + SUBMIT AFTER WORDS (default 3) are saved between runs.
      * 2.1.0: codes are redeemed through the game's own CODES window (Redeem.Mode = "gui"):
        the code is typed into the "Code ici..." box and the "Valider" button is pressed.
        If the window is closed or not built yet, the HUD "Codes" button opens it first.
      * 2.2.0: every press is checked before it happens. The virtual mouse only clicks once the
        game reports the pointer over the right button (2.1.0 could hit the button next to it,
        which opened the inventory). Fallbacks: UI selection + Enter, the game's own handlers,
        Enter in the code box. SCAN prints ready-to-paste paths, COPY LOG copies the log.
      * 2.3.0: the owner may give the words one message at a time ("JumpScare — USE CODE :",
        then "JumpScare — WE", "JumpScare — LOVE", ...). The CODES window opens as soon as the
        trigger appears, every word is typed into "Code ici..." as it arrives, glued and in
        capitals (WELOVEJUMPSCARE), and Valider is pressed the moment the last word lands: the
        mouse already rests on it, so that costs one click.
      * 2.4.0: only the owner's banner at the top of the screen is read ("JumpScare: ..."),
        never game messages at the bottom ("code is SOLD OUT"). Triggers in any spelling:
        CODE IS, USE CODE, THE CODE IS, START CODE, WRITE THIS CODE, CODEE ISS, THEE CODEE ISS...
        One word per announcement after the trigger, his chatter in between is skipped.
      * 2.5.0: riddle mode ("THE RIDDLE IS" / "RIDDLE IS", then a calculation such as
        12000 + 5000: the answer is typed into the CODES window and sent), RESET ALL,
        a new compact 3D interface, faster press (down and up in the same frame).
      * 2.6.0: ANNOUNCE in the menu: a test banner like the owner's (his picture, his name,
        your text), only on your screen, read by the sniper like a real one. Faster: new
        announcement labels are read the frame they appear, typed words settle sooner.

    UNSET on purpose (game specific, never guessed)
      Config.GameProfile.Gui.TextBoxPath / SubmitPath / OpenPath   pin exact instances (optional)
      Config.GameProfile.Redeem.Path           only for Mode = "remote"
      Config.GameProfile.AnnouncementRemotePath  optional, an announcement RemoteEvent
]]

if not game:IsLoaded() then
    game.Loaded:Wait()
end

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")
local HttpService = game:GetService("HttpService")
local Workspace = game:GetService("Workspace")
local GuiService = game:GetService("GuiService")
local okVim, VirtualInputManager = pcall(game.GetService, game, "VirtualInputManager")
local okCore, CoreGui = pcall(game.GetService, game, "CoreGui")

local LocalPlayer = Players.LocalPlayer
local env = (getgenv and getgenv()) or _G

--------------------------------------------------------------------------------
-- Config (everything game-dependent or tunable lives here)
--------------------------------------------------------------------------------

local Config = {
    Version = "2.6.0",
    ToggleKey = Enum.KeyCode.RightShift,
    SettingsFile = "FireCodeRedeemer_settings.json",

    Defaults = {
        AutoSubmit = true,
        SubmitAfterWords = 3,
        RiddleAuto = true,
    },

    DedupeSeconds = 180, -- the same code is ignored again for this long
    -- Right after a submit, a "code" made only of these words is the game answering, not the owner.
    ReplyWords = { "invalid", "expired", "redeemed", "already", "used", "wrong", "incorrect", "valid",
        "claimed", "success", "successfully", "not", "active", "inactive", "exist", "found", "error",
        "sold", "out", "limit", "reached", "max" },
    SettleSeconds = 0.35, -- longest wait before a word typed letter by letter counts as finished
    SettleMin = 0.06, -- shortest such wait (the real wait follows the typing speed)
    SettleFactor = 2.5, -- a typed word is finished after this many typing steps without change
    TypingDeltaMax = 2, -- growth of <= this many characters per update = typewriter text
    ContinueSeconds = 90, -- after "USE CODE :", how long to wait for the next word
    -- Never part of a code: the owner's chatter and game messages between the words.
    NoiseWords = { "word", "words", "mot", "mots", "next", "spawned", "joined", "stole", "stolen", "seconds", "secondes" },
    -- How the words become the code: WE LOVE JUMPSCARE -> WELOVEJUMPSCARE
    CodeFormat = { Joiner = "", Upper = true },
    -- Only texts whose centre is in this top part of the screen are read (the owner's banner).
    AnnouncementZone = 0.45,
    -- Only announcements by these names (the purple name in your screenshots). {} = anyone.
    OwnerNames = { "JumpScare" },
    -- After the trigger, each announcement brings one word; longer messages are chatter.
    OneWordPerMessage = true,
    -- ANNOUNCE in the menu: a test banner like the owner's, only on your screen.
    TestAnnounce = {
        Seconds = 6, -- how long the banner stays after the last SEND
        NameColor = Color3.fromRGB(162, 84, 255),
    },
    -- Riddles: "JumpScare: THE RIDDLE IS" then "JumpScare: 12000 + 5000" -> 17000 is sent.
    Riddle = {
        ExtraTriggers = {}, -- more phrases besides "riddle is" / "riddle:", e.g. "math time"
        WaitSeconds = 120, -- after the trigger, how long to wait for the calculation
        Decimals = 2, -- 10 / 3 -> 3.33
    },

    -- Extra trigger phrases, e.g. { phrase = "redeem code", skipIs = true }
    ExtraTriggers = {},

    GameProfile = {
        -- UNSET. Optional: path of a RemoteEvent whose OnClientEvent args carry the
        -- announcement text, e.g. { "ReplicatedStorage", "Remotes", "Announcement" }
        AnnouncementRemotePath = nil,

        Redeem = {
            -- "gui": type the code into the game's CODES window and press its button (default)
            -- "remote": fire Path directly
            Mode = "gui",
            -- UNSET. Only for Mode = "remote". The remote that redeems a code, e.g. { "ReplicatedStorage", "Remotes", "RedeemCode" }
            Path = nil,
            -- UNSET. function(code) return { code } end  -- only if the game wants other arguments
            BuildArgs = nil,
            CaseMode = "keep", -- "keep" | "upper" | "lower"
            -- UNSET. Optional RemoteEvent the server fires with the redeem result text.
            ResultPath = nil,
        },

        -- The game's CODES window. The texts below come from your two screenshots
        -- (visible text, not instance names): box placeholder "Code ici...", button
        -- "Valider", HUD button "Codes", close button "x".
        Gui = {
            TextBoxHints = { "code" }, -- matched inside the box's PlaceholderText (or Text)
            SubmitTexts = { "valider", "redeem", "submit", "claim", "confirm", "enter" }, -- exact button text
            OpenTexts = { "codes" }, -- exact text of the HUD button
            OpenNames = { "code" }, -- a HUD button whose instance Name contains this also counts
            WindowHints = { "redeem", "code" }, -- texts inside the window ("Redeem codes from ...")
            CloseTexts = { "x" },
            -- UNSET. Exact instances under PlayerGui once SCAN has shown them,
            -- e.g. { "CodesGui", "Main", "Input" }. Pinned paths win over text search.
            TextBoxPath = nil,
            SubmitPath = nil,
            OpenPath = nil,
            OpenTimeout = 2.5, -- seconds to wait for the window after pressing "Codes"
            FeedbackWait = 1.5, -- seconds before reading the game's answer
            CloseAfterSubmit = true, -- only closes the window if the script opened it
        },
    },
}

local Theme = {
    Bg = Color3.fromRGB(12, 8, 9),
    Panel = Color3.fromRGB(26, 14, 15),
    PanelHi = Color3.fromRGB(42, 22, 24),
    Stroke = Color3.fromRGB(104, 30, 36),
    Red = Color3.fromRGB(232, 52, 60),
    RedDark = Color3.fromRGB(128, 22, 28),
    Text = Color3.fromRGB(246, 236, 236),
    Muted = Color3.fromRGB(168, 134, 136),
    Good = Color3.fromRGB(110, 226, 150),
    Warn = Color3.fromRGB(255, 190, 84),
    Bad = Color3.fromRGB(255, 96, 96),
    White = Color3.fromRGB(255, 255, 255),
}

-- The pure logic sits in its own function so the main chunk stays far below Luau's limit of
-- 200 local variables per function.
local Parser, Detector, SettingsLogic, GuiText, GuiPick, Riddle, RiddleDetector, Tests = (function()
--[[ DETECTOR_BEGIN ]]
--------------------------------------------------------------------------------
-- Detector: pure logic, no Roblox objects. Tested at load and in the test harness.
--------------------------------------------------------------------------------

local Parser = {}

-- "the code is", "bro the code is", "ok the code is" all contain "code is". Letters may be
-- doubled ("codee iss", "thee codee iss") and "is" may end in z: owners misspell on purpose.
Parser.DefaultTriggers = {
    { phrase = "use code", skipIs = true },
    { phrase = "new code", skipIs = true },
    { phrase = "start code", skipIs = true },
    { phrase = "write this code", skipIs = true },
    { phrase = "code is", skipIs = false },
}

-- Between a sender name and his message ("JumpScare:", "JumpScare —"). The sender is what
-- stands before the first of these: "JumpScare: BRO THE CODE IS" -> "JumpScare:".
Parser.SenderSeparators = { ":", "\226\128\148", "\226\128\147", "|", "\194\187", ">", " - " }

local function fuzzyWord(word)
    if word == "is" then
        return "i+[sz]+"
    end
    local out = {}
    for c in word:gmatch(".") do
        if c:match("%a") then
            table.insert(out, c .. "+")
        elseif c:match("%w") then
            table.insert(out, c)
        else
            table.insert(out, "%" .. c)
        end
    end
    return table.concat(out)
end

function Parser.compile(list)
    local out = {}
    for _, trigger in ipairs(list) do
        local parts = {}
        for word in trigger.phrase:lower():gmatch("%S+") do
            table.insert(parts, trigger.exact and (word:gsub("%p", "%%%0")) or fuzzyWord(word))
        end
        table.insert(out, {
            phrase = trigger.phrase,
            skipIs = trigger.skipIs == true,
            pattern = "%f[%w]" .. table.concat(parts, "%s+") .. "%f[%W]",
        })
    end
    return out
end

-- Removes rich text tags, invisible characters and odd spacing. Keeps letter case.
function Parser.clean(raw)
    if type(raw) ~= "string" then
        return ""
    end
    local s = raw
    s = s:gsub("<[^>]*>", "")
    s = s:gsub("\239\187\191", "")
    s = s:gsub("\226\128[\139\140\141]", "")
    s = s:gsub("\194\160", " ")
    s = s:gsub("\226\128\175", " ")
    s = s:gsub("%c", " ")
    s = s:gsub("%s+", " ")
    s = s:match("^%s*(.-)%s*$")
    return s
end

local function trim(s)
    return (s:match("^%s*(.-)%s*$"))
end

-- Words of a text: split on spaces, punctuation and emoji around each word removed.
function Parser.words(text, limit)
    local words = {}
    for token in text:gmatch("%S+") do
        local word = token:gsub("^[^%w]+", "")
        word = word:gsub("[^%w]+$", "")
        if word ~= "" then
            table.insert(words, word)
            if limit and #words >= limit then
                break
            end
        end
    end
    return words
end

local function findTrigger(lower, compiled, init)
    local bestStart, bestEnd, bestTrigger
    for _, trigger in ipairs(compiled) do
        local s, e = lower:find(trigger.pattern, init)
        if s and (not bestStart or s < bestStart or (s == bestStart and e > bestEnd)) then
            bestStart, bestEnd, bestTrigger = s, e, trigger
        end
    end
    return bestStart, bestEnd, bestTrigger
end

-- nil when the text holds no trigger. Otherwise { tokens, trigger, prefix }: tokens are the
-- words AFTER the trigger (at most maxWords + 1, the extra one proves the last needed word is
-- finished), prefix is what stands before the trigger (a sender name, a title).
function Parser.parse(clean, maxWords, compiled)
    local lower = clean:lower()
    local s, e, trigger = findTrigger(lower, compiled, 1)
    if not s then
        return nil
    end
    local restStart = e + 1
    if trigger.skipIs then
        local after = lower:match("^%s*i+[sz]+()%f[%W]", restStart)
        if after then
            restStart = after
        end
    end
    -- a second trigger in the same text starts another announcement: stop before it
    local nextStart = findTrigger(lower, compiled, restStart)
    local restEnd = nextStart and (nextStart - 1) or #clean
    return {
        tokens = Parser.words(clean:sub(restStart, restEnd), maxWords + 1),
        trigger = trigger.phrase,
        prefix = trim(clean:sub(1, s - 1)),
    }
end

function Parser.sender(prefix)
    local cut = nil
    for _, separator in ipairs(Parser.SenderSeparators) do
        local s, e = prefix:find(separator, 1, true)
        if s and (not cut or e < cut) and prefix:sub(1, s - 1):find("[%w_]") then
            cut = e
        end
    end
    if not cut then
        return { text = "", lower = "", tokens = {}, strict = false }
    end
    local text = trim(prefix:sub(1, cut))
    local tokens = {}
    for token in text:lower():gmatch("[%w_]+") do
        table.insert(tokens, token)
    end
    return { text = text, lower = text:lower(), tokens = tokens, strict = true }
end

-- Cheap first look: does the text contain "code" in any spelling?
function Parser.mentionsCode(text)
    return text:lower():find("c+o+d+e+") ~= nil
end

-- The text after the exact sender prefix ("JumpScare —"), or nil when it does not start with it.
function Parser.afterPrefix(text, prefixLower)
    if prefixLower == "" or text:lower():sub(1, #prefixLower) ~= prefixLower then
        return nil
    end
    return text:sub(#prefixLower + 1)
end

-- The text after the sender's name words, or nil when the text does not start with them.
function Parser.afterSender(text, tokens)
    if #tokens == 0 then
        return nil
    end
    local lower = text:lower()
    local pos = 1
    for _, token in ipairs(tokens) do
        local s, e = lower:find("[%w_]+", pos)
        if not s or lower:sub(s, e) ~= token then
            return nil
        end
        pos = e + 1
    end
    return text:sub(pos)
end

local function copyList(list)
    local out = {}
    for i, v in ipairs(list) do
        out[i] = v
    end
    return out
end

local function isPrefix(prefix, list)
    if #prefix > #list then
        return false
    end
    for i = 1, #prefix do
        if prefix[i] ~= list[i] then
            return false
        end
    end
    return true
end

local function sameList(a, b)
    return #a == #b and isPrefix(a, b)
end

-- all equals words except that its last word is a longer version of the last word of words.
local function extendsLast(words, all)
    local n = #words
    if n == 0 or #all < n or all[n] == words[n] or all[n]:sub(1, #words[n]) ~= words[n] then
        return false
    end
    for i = 1, n - 1 do
        if all[i] ~= words[i] then
            return false
        end
    end
    return true
end

-- Typewriter text: the last token may be half typed, so it is not a word yet.
local function stableWords(tokens, need, typing)
    local count
    if #tokens > need then
        count = need
    elseif typing then
        count = math.max(0, #tokens - 1)
    else
        count = #tokens
    end
    local words = {}
    for i = 1, count do
        words[i] = tokens[i]
    end
    return words, (typing and #tokens > 0 and #tokens <= need)
end

--[[
    A session starts at a trigger ("JumpScare — USE CODE :"). Its words come from the trigger
    text itself and from the messages that follow it ("JumpScare — WE", "JumpScare — LOVE"...),
    on the same label or on new labels. A message is part of the session when it starts with
    the sender's name, or (no sender name) when it is on the trigger label or on a label made
    for this announcement next to it. A message is only read once it stopped being typed.
]]
local Detector = {}
Detector.__index = Detector

function Detector.new(opts)
    opts = opts or {}
    local triggers = copyList(opts.triggers or Parser.DefaultTriggers)
    for _, extra in ipairs(opts.extraTriggers or {}) do
        table.insert(triggers, extra)
    end
    local noise = {}
    for _, word in ipairs(opts.noiseWords or {}) do
        noise[word:lower()] = true
    end
    return setmetatable({
        compiled = Parser.compile(triggers),
        getWordCount = opts.getWordCount or function()
            return 3
        end,
        dedupeSeconds = opts.dedupeSeconds or 180,
        settleMin = opts.settleMin or 0.12,
        settleMax = opts.settleMax or 0.35,
        settleFactor = opts.settleFactor or 3,
        typingDeltaMax = opts.typingDeltaMax or 2,
        continueSeconds = opts.continueSeconds or 90,
        correctionSeconds = opts.correctionSeconds or 3,
        mirrorSeconds = opts.mirrorSeconds or 0.6,
        noise = noise,
        isRelated = opts.isRelated or function(origin, key)
            return origin == key
        end,
        -- false = this trigger is not in an announcement we listen to (another sender)
        allowTrigger = opts.allowTrigger or function()
            return true
        end,
        oneWordPerMessage = opts.oneWordPerMessage == true,
        sources = {}, -- text source -> what it showed last, typing state, its session / message
        sessions = {}, -- open sessions and recently finished ones, oldest first
        recent = {}, -- upper-cased code -> time of the first completion
        sessionCounter = 0,
    }, Detector)
end

local function newSource(now)
    return { lastNorm = "", lastChange = now, typing = false, interval = nil, pending = false, session = nil, segment = nil }
end

function Detector:hasOpen()
    for _, session in ipairs(self.sessions) do
        if session.status == "open" then
            return true
        end
    end
    return false
end

function Detector:_latestOpen()
    for i = #self.sessions, 1, -1 do
        if self.sessions[i].status == "open" then
            return self.sessions[i]
        end
    end
    return nil
end

-- Remember text that was already on screen when we started, without reporting it.
function Detector:seed(key, rawText)
    local norm = Parser.clean(rawText)
    if norm ~= "" and Parser.mentionsCode(norm) then
        local src = newSource(0)
        src.lastNorm = norm
        self.sources[key] = src
    end
end

function Detector:_wordEvent(session, index, need)
    return {
        kind = "word",
        session = session.id,
        source = session.origin,
        index = index,
        word = session.words[index],
        words = copyList(session.words),
        need = need,
    }
end

function Detector:_arm(key, parsed, now, events)
    self.sessionCounter += 1
    local session = {
        id = self.sessionCounter,
        status = "open",
        origin = key,
        trigger = parsed.trigger,
        sender = Parser.sender(parsed.prefix),
        armedAt = now,
        lastProgress = now,
        base = {}, -- words from the trigger text itself
        segments = {}, -- the messages after it
        words = {}, -- words already reported
    }
    table.insert(self.sessions, session)
    table.insert(events, {
        kind = "armed",
        session = session.id,
        source = key,
        trigger = parsed.trigger,
        sender = session.sender.text,
        need = self.getWordCount(),
        words = {},
    })
    return session
end

function Detector:_abort(session, reason, events)
    session.status = "aborted"
    table.insert(events, {
        kind = "abort",
        session = session.id,
        source = session.origin,
        reason = reason,
        words = copyList(session.words),
    })
end

function Detector:_complete(session, now, events, revised)
    session.status = "complete"
    session.completedAt = now
    local code = table.concat(session.words, " ")
    local upper = code:upper()
    local first = self.recent[upper]
    local duplicate = first ~= nil and (now - first) < self.dedupeSeconds
    if not duplicate then
        self.recent[upper] = now
    end
    table.insert(events, {
        kind = "complete",
        session = session.id,
        source = session.origin,
        code = code,
        words = copyList(session.words),
        duplicate = duplicate,
        revised = revised == true,
    })
    -- the announcement is over: armed copies that never got a word (shadow labels) go too
    for _, other in ipairs(self.sessions) do
        if other ~= session and other.status == "open" and #other.words == 0 then
            self:_abort(other, "another announcement completed", events)
        end
    end
end

-- Words of the session so far: the trigger text, then every finished message in order.
function Detector:_collect(session, need)
    local all = {}
    for _, word in ipairs(session.base) do
        if #all >= need then
            return all
        end
        table.insert(all, word)
    end
    for _, seg in ipairs(session.segments) do
        if seg.state == "pending" then
            break -- later messages wait for this one
        end
        if seg.state == "committed" then
            for _, word in ipairs(seg.words) do
                if #all >= need then
                    return all
                end
                table.insert(all, word)
            end
        end
    end
    return all
end

function Detector:_commit(session, now, events)
    local need = self.getWordCount()
    local all = self:_collect(session, need)
    local words = session.words
    if session.status == "open" then
        if extendsLast(words, all) then
            -- a pause inside the last word: it was read too early, now it is complete
            words[#words] = all[#words]
            table.insert(events, self:_wordEvent(session, #words, need))
        end
        if not isPrefix(words, all) then
            -- an earlier word turned out to be part of something else
            session.words = copyList(all)
            words = session.words
            table.insert(events, {
                kind = "rewind",
                session = session.id,
                source = session.origin,
                words = copyList(words),
                need = need,
            })
        end
        for i = #words + 1, #all do
            words[i] = all[i]
            session.lastProgress = now
            table.insert(events, self:_wordEvent(session, i, need))
        end
        if #words >= need then
            self:_complete(session, now, events, false)
        end
    elseif session.status == "complete" and now - session.completedAt <= self.correctionSeconds then
        if #all == #words and extendsLast(words, all) then
            words[#words] = all[#words]
            self:_complete(session, now, events, true)
        end
    end
end

function Detector:_applyTrigger(key, src, parsed, typing, now, events)
    local need = self.getWordCount()
    local words, pending = stableWords(parsed.tokens, need, typing)
    src.pending = pending
    if src.segment then
        src.segment.keys[key] = nil
        src.segment = nil
    end
    local session = src.session
    local hasMessages = false
    if session then
        for _, seg in ipairs(session.segments) do
            if seg.state == "committed" then
                hasMessages = true
                break
            end
        end
    end
    if session and not hasMessages and session.status == "open" and isPrefix(session.base, words) then
        session.base = words -- the same announcement growing
    elseif session and not hasMessages and session.status == "complete" and sameList(session.base, words) then
        return -- same code, only decoration changed
    else
        if session and session.status == "open" then
            self:_abort(session, "announcement was replaced", events)
        end
        session = self:_arm(key, parsed, now, events)
        session.base = words
        src.session = session
    end
    self:_commit(session, now, events)
end

-- Could this non-trigger text belong to the session? (Its content is checked later.)
-- With a sender ("JumpScare —") only his messages count, from any label. Without one, only
-- the trigger label and labels made for this announcement next to it.
function Detector:_accepts(session, key, norm)
    local sender = session.sender
    if sender.strict then
        if Parser.afterPrefix(norm, sender.lower) then
            return true, true
        end
        return false, false
    end
    return self.isRelated(session.origin, key, session.armedAt) == true, false
end

-- The words a finished message adds, or nil and the reason it is not part of the code.
function Detector:_wordsFor(session, seg)
    local rest
    if seg.trusted then
        rest = Parser.afterPrefix(seg.norm, session.sender.lower) or ""
    else
        rest = Parser.afterSender(seg.norm, session.sender.tokens) or seg.norm -- drop a leading name
    end
    rest = trim(rest)
    local ending = rest:sub(-1)
    if ending == ":" or ending == "?" then
        return nil, "announces something, not a word"
    end
    local words = Parser.words(rest)
    if #words == 0 then
        return nil, "no word"
    end
    for _, word in ipairs(words) do
        if self.noise[word:lower()] then
            return nil, "noise word '" .. word .. "'"
        end
        if not seg.trusted and (not word:match("^%w+$") or not word:match("%a")) then
            return nil, "not a code word '" .. word .. "'"
        end
    end
    return words, nil
end

function Detector:_settleSegment(seg, now, events)
    if seg.state ~= "pending" then
        return
    end
    local session = seg.session
    if session.status == "aborted" then
        seg.state = "rejected"
        return
    end
    local need = self.getWordCount()
    local before = #session.base
    for _, other in ipairs(session.segments) do
        if other == seg then
            break
        end
        if other.state == "committed" then
            before += #other.words
        end
    end
    local words, why = self:_wordsFor(session, seg)
    if words and self.oneWordPerMessage and #words > 1 then
        words, why = nil, "one word per message, this one has " .. #words
    end
    if words and #words > need - before then
        words, why = nil, string.format("%d words but only %d missing", #words, math.max(0, need - before))
    end
    if words then
        seg.state, seg.words = "committed", words
    else
        seg.state, seg.words = "rejected", {}
        if why ~= "no word" then
            table.insert(events, {
                kind = "ignored",
                session = session.id,
                source = seg.key,
                text = seg.norm,
                reason = why,
            })
        end
    end
    self:_commit(session, now, events)
end

function Detector:_settleLater(seg, src, typing, now, events)
    if typing then
        src.pending = true
    else
        src.pending = false
        self:_settleSegment(seg, now, events)
    end
end

-- A text without trigger: maybe the next word of an armed announcement.
function Detector:_continuation(key, src, norm, typing, now, events)
    if src.session and src.session.status ~= "open" then
        src.session = nil -- that announcement is over; this label now shows something else
    end
    local old = src.segment
    if old and old.session.status ~= "aborted" and #norm > #old.norm and norm:sub(1, #old.norm) == old.norm then
        -- the same message keeps growing (typed letter by letter)
        old.norm = norm
        old.state = "pending"
        self:_settleLater(old, src, typing, now, events)
        return
    end
    src.segment = nil
    if old then
        old.keys[key] = nil
    end
    local session = src.session or self:_latestOpen()
    if not session or norm == "" then
        return
    end
    local accepted, trusted = self:_accepts(session, key, norm)
    if not accepted then
        local typingName = session.sender.lower:sub(1, #norm) == norm:lower()
        if key == session.origin and not typingName then
            table.insert(events, {
                kind = "ignored",
                session = session.id,
                source = key,
                text = norm,
                reason = "not from " .. session.sender.text,
            })
        end
        return
    end
    local last = session.segments[#session.segments]
    if last and last.state ~= "rejected" then
        local same = last.norm == norm
        local copy = old ~= last and now - last.startedAt <= self.mirrorSeconds
            and (last.norm:sub(1, #norm) == norm or norm:sub(1, #last.norm) == last.norm)
        if same or copy then
            -- the same message again: a shadow / outline copy of the label, or shown twice
            last.keys[key] = true
            src.segment = last
            if #norm > #last.norm then
                last.norm = norm
                last.state = "pending"
            end
            if last.state == "pending" then
                src.typing, src.pending = true, true -- the label still being typed decides
            end
            return
        end
    end
    local seg = {
        session = session,
        keys = { [key] = true },
        key = key,
        norm = norm,
        state = "pending",
        words = {},
        startedAt = now,
        trusted = trusted,
    }
    table.insert(session.segments, seg)
    src.segment = seg
    self:_settleLater(seg, src, typing, now, events)
end

-- A label went away. A message it was still typing is not used.
function Detector:forget(key, now)
    local events = {}
    local src = self.sources[key]
    self.sources[key] = nil
    local seg = src and src.segment
    if seg then
        seg.keys[key] = nil
        if seg.state == "pending" and next(seg.keys) == nil then
            seg.state = "rejected"
            self:_commit(seg.session, now or src.lastChange, events)
        end
    end
    return events
end

function Detector:_parse(key, norm)
    if not Parser.mentionsCode(norm) then
        return nil
    end
    local parsed = Parser.parse(norm, self.getWordCount(), self.compiled)
    if parsed and not self.allowTrigger(key, parsed.prefix) then
        return nil
    end
    return parsed
end

-- Feed the current text of one source. Returns a list of events.
function Detector:feed(key, rawText, now)
    local events = {}
    local norm = Parser.clean(rawText)
    local src = self.sources[key]
    if src and src.lastNorm == norm then
        return events
    end
    local parsed = self:_parse(key, norm)
    if not src then
        if not parsed and not self:_latestOpen() then
            return events -- nothing armed and no trigger here: not worth remembering
        end
        src = newSource(now)
        self.sources[key] = src
    end
    local last = src.lastNorm
    local typing = last ~= "" and #norm > #last and (#norm - #last) <= self.typingDeltaMax and norm:sub(1, #last) == last
    if typing then
        local dt = now - src.lastChange
        src.interval = src.interval and (src.interval + dt) / 2 or dt
    end
    src.lastNorm, src.lastChange, src.typing = norm, now, typing
    if parsed then
        self:_applyTrigger(key, src, parsed, typing, now, events)
    else
        self:_continuation(key, src, norm, typing, now, events)
    end
    return events
end

-- Call every frame: finishes words once their text stopped changing, drops stale sessions.
function Detector:tick(now)
    local events = {}
    for key, src in pairs(self.sources) do
        if src.typing and src.pending then
            -- wait about three typing steps, within [settleMin, settleMax]
            local settle = math.min(self.settleMax, math.max(self.settleMin, self.settleFactor * (src.interval or self.settleMax)))
            if now - src.lastChange >= settle then
                src.typing = false
                src.pending = false
                local parsed = self:_parse(key, src.lastNorm)
                if parsed then
                    self:_applyTrigger(key, src, parsed, false, now, events)
                elseif src.segment then
                    self:_settleSegment(src.segment, now, events)
                end
            end
        end
    end
    for _, session in ipairs(self.sessions) do
        if session.status == "open" and now - session.lastProgress > self.continueSeconds then
            self:_abort(session, "no new word for " .. self.continueSeconds .. " s", events)
        end
    end
    for i = #self.sessions, 1, -1 do
        local session = self.sessions[i]
        if session.status == "aborted" or (session.status == "complete" and now - session.completedAt > self.correctionSeconds) then
            table.remove(self.sessions, i)
        end
    end
    return events
end

local SettingsLogic = {}
SettingsLogic.MinWords = 1
SettingsLogic.MaxWords = 6

function SettingsLogic.sanitize(input, defaults)
    local out = {
        AutoSubmit = defaults.AutoSubmit,
        SubmitAfterWords = defaults.SubmitAfterWords,
        RiddleAuto = defaults.RiddleAuto ~= false,
    }
    if type(input) == "table" then
        if type(input.AutoSubmit) == "boolean" then
            out.AutoSubmit = input.AutoSubmit
        end
        if type(input.RiddleAuto) == "boolean" then
            out.RiddleAuto = input.RiddleAuto
        end
        local n = input.SubmitAfterWords
        if type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge then
            out.SubmitAfterWords = math.clamp(math.floor(n), SettingsLogic.MinWords, SettingsLogic.MaxWords)
        end
    end
    return out
end

-- Text matching for the game's own GUI (pure).
local GuiText = {}

function GuiText.normalize(text)
    return Parser.clean(text):lower()
end

-- Exact match, ignoring case and decoration around the word ("Codes!", "[X]").
function GuiText.matchesExact(text, list)
    local n = GuiText.normalize(text)
    n = (n:gsub("^[^%w]+", ""))
    n = (n:gsub("[^%w]+$", ""))
    if n == "" then
        return false
    end
    for _, wanted in ipairs(list) do
        if n == wanted:lower() then
            return true
        end
    end
    return false
end

function GuiText.contains(text, list)
    local n = GuiText.normalize(text)
    if n == "" then
        return false
    end
    for _, wanted in ipairs(list) do
        if n:find(wanted:lower(), 1, true) then
            return true
        end
    end
    return false
end

-- true when every word is one of replyWords ("invalid", "already redeemed").
function GuiText.looksLikeReply(code, replyWords)
    local any = false
    for word in code:gmatch("%S+") do
        any = true
        local lower, hit = word:lower(), false
        for _, reply in ipairs(replyWords) do
            if lower == reply then
                hit = true
                break
            end
        end
        if not hit then
            return false
        end
    end
    return any
end

local GuiPick = {}

-- rects are { x, y, w, h }. A rect containing the point wins (smallest first), else the nearest
-- centre within reach. Rects bigger than maxW x maxH (full-screen click catchers, whole
-- windows) are never picked.
function GuiPick.nearest(px, py, rects, reach, maxW, maxH)
    local inside, insideArea = nil, math.huge
    local near, nearDistance = nil, math.huge
    for i, r in ipairs(rects) do
        if r.w > 0 and r.h > 0 and r.w <= maxW and r.h <= maxH then
            if px >= r.x and px <= r.x + r.w and py >= r.y and py <= r.y + r.h then
                if r.w * r.h < insideArea then
                    inside, insideArea = i, r.w * r.h
                end
            else
                local dx, dy = r.x + r.w / 2 - px, r.y + r.h / 2 - py
                local distance = math.sqrt(dx * dx + dy * dy)
                if distance < nearDistance then
                    near, nearDistance = i, distance
                end
            end
        end
    end
    if inside then
        return inside, "under"
    end
    if near and nearDistance <= reach then
        return near, "near"
    end
    return nil, nil
end

--------------------------------------------------------------------------------
-- Riddles: "JumpScare: THE RIDDLE IS" then "JumpScare: 12000 + 5000" -> 17000.
-- Pure logic, separate from the code detector. The calculation is read by a small
-- parser (numbers, + - * / ^, brackets); text from the game is never run as code.
--------------------------------------------------------------------------------

local Riddle = {}

-- "the riddle is", "riddle is", "RIDDLEE ISS", "riddle iz"
Riddle.DefaultTriggers = { "riddle is" }
-- "riddle:" / "RIDDLE :"
Riddle.RawPatterns = { "%f[%w]r+i+d+l+e+%s*:" }

local function collapseRepeats(word)
    local out, last = {}, nil
    for c in word:gmatch(".") do
        if c ~= last then
            table.insert(out, c)
        end
        last = c
    end
    return table.concat(out)
end

function Riddle.compile(phrase)
    local parts = {}
    for word in phrase:lower():gmatch("%S+") do
        table.insert(parts, fuzzyWord(collapseRepeats(word)))
    end
    return "%f[%w]" .. table.concat(parts, "%s*") .. "%f[%W]"
end

function Riddle.compileAll(extra)
    local list = {}
    for _, phrase in ipairs(Riddle.DefaultTriggers) do
        table.insert(list, Riddle.compile(phrase))
    end
    for _, pattern in ipairs(Riddle.RawPatterns) do
        table.insert(list, pattern)
    end
    for _, phrase in ipairs(extra or {}) do
        table.insert(list, Riddle.compile(phrase))
    end
    return list
end

function Riddle.findTrigger(lower, patterns)
    local bestStart, bestEnd
    for _, pattern in ipairs(patterns) do
        local s, e = lower:find(pattern)
        if s and (not bestStart or s < bestStart) then
            bestStart, bestEnd = s, e
        end
    end
    return bestStart, bestEnd
end

local WordOperators = {
    { "multiplied%s+by", "*" },
    { "divided%s+by", "/" },
    { "to%s+the%s+power%s+of", "^" },
    { "times", "*" },
    { "plus", "+" },
    { "minus", "-" },
    { "over", "/" },
}

-- Lower case, symbols and words turned into + - * / ^.
function Riddle.normalize(text)
    local s = " " .. text:lower() .. " "
    s = s:gsub("\195\151", "*") -- ×
    s = s:gsub("\195\183", "/") -- ÷
    s = s:gsub("\226\136\146", "-") -- − (minus sign)
    s = s:gsub("\226\128\147", "-") -- – (en dash)
    s = s:gsub("\226\128\148", "-") -- — (em dash)
    s = s:gsub("\226\136\151", "*") -- ∗
    for _, pair in ipairs(WordOperators) do
        s = s:gsub("%f[%a]" .. pair[1] .. "%f[%A]", " " .. pair[2] .. " ")
    end
    s = s:gsub("%*%*", "^")
    -- an x between two values means times: "5 x 3", "(2+3)x4"
    local count
    repeat
        s, count = s:gsub("([%d%)])%s*x%s*([%d%(])", "%1*%2")
    until count == 0
    return s
end

local Suffix = { k = 1e3, m = 1e6, b = 1e9 }

-- A number at position i: 12000, 12,000, 12.5, .5, 1,5 (decimal comma), 12k, 1.5m.
local function readNumber(s, i)
    local digits, j = s:match("^(%d[%d,]*)()", i)
    local value
    if not digits then
        local decimal, j2 = s:match("^(%.%d+)()", i)
        if not decimal then
            return nil
        end
        value, j = tonumber("0" .. decimal), j2
    else
        if digits:sub(-1) == "," then
            digits, j = digits:sub(1, -2), j - 1
        end
        local clean = digits
        if digits:find(",") then
            local thousands = true
            for group in digits:gmatch(",(%d*)") do
                if #group ~= 3 then
                    thousands = false
                end
            end
            if thousands then
                clean = (digits:gsub(",", ""))
            else
                local whole, fraction = digits:match("^(%d+),(%d+)$")
                if not whole then
                    return nil
                end
                clean = whole .. "." .. fraction
            end
        end
        if not clean:find("%.") then
            local fraction, j3 = s:match("^%.(%d+)()", j)
            if fraction then
                clean, j = clean .. "." .. fraction, j3
            end
        end
        value = tonumber(clean)
    end
    if not value then
        return nil
    end
    local suffix = s:match("^([kmb])%f[%A]", j)
    if suffix then
        value, j = value * Suffix[suffix], j + 1
    end
    return value, j
end

local function tokenize(s, start)
    local tokens, i = {}, start
    while i <= #s do
        local c = s:sub(i, i)
        if c:match("%s") then
            i += 1
        elseif c:match("[%d%.]") then
            if #tokens > 0 and tokens[#tokens].kind == "num" then
                break -- two numbers in a row: the calculation is over
            end
            local value, nextIndex = readNumber(s, i)
            if not value then
                break
            end
            table.insert(tokens, { kind = "num", value = value })
            i = nextIndex
        elseif c:match("[%+%-%*/%^%(%)]") then
            table.insert(tokens, { kind = "op", value = c })
            i += 1
        else
            break
        end
    end
    return tokens
end

-- value, tokens used, binary operators used. nil when the tokens are not a calculation.
local function evaluate(tokens)
    local pos, operators = 1, 0
    local expr, term, power, unary, primary
    local function isOp(token, ...)
        if not token or token.kind ~= "op" then
            return false
        end
        for _, op in ipairs({ ... }) do
            if token.value == op then
                return true
            end
        end
        return false
    end
    primary = function()
        local token = tokens[pos]
        if not token then
            return nil
        end
        if token.kind == "num" then
            pos += 1
            return token.value
        end
        if isOp(token, "(") then
            pos += 1
            local value = expr()
            if value == nil or not isOp(tokens[pos], ")") then
                return nil
            end
            pos += 1
            return value
        end
        return nil
    end
    unary = function()
        local token = tokens[pos]
        if isOp(token, "-", "+") then
            pos += 1
            local value = unary()
            if value == nil then
                return nil
            end
            return token.value == "-" and -value or value
        end
        return primary()
    end
    power = function()
        local base = unary()
        if base == nil then
            return nil
        end
        if isOp(tokens[pos], "^") then
            pos += 1
            operators += 1
            local exponent = power()
            if exponent == nil then
                return nil
            end
            return base ^ exponent
        end
        return base
    end
    term = function()
        local value = power()
        if value == nil then
            return nil
        end
        while isOp(tokens[pos], "*", "/") do
            local op = tokens[pos].value
            pos += 1
            operators += 1
            local rhs = power()
            if rhs == nil then
                return nil
            end
            if op == "*" then
                value = value * rhs
            elseif rhs == 0 then
                return nil
            else
                value = value / rhs
            end
        end
        return value
    end
    expr = function()
        local value = term()
        if value == nil then
            return nil
        end
        while isOp(tokens[pos], "+", "-") do
            local op = tokens[pos].value
            pos += 1
            operators += 1
            local rhs = term()
            if rhs == nil then
                return nil
            end
            value = op == "+" and value + rhs or value - rhs
        end
        return value
    end
    local value = expr()
    return value, pos - 1, operators
end

local function numberText(value)
    if value == math.floor(value) and math.abs(value) < 1e15 then
        return string.format("%d", value)
    end
    return tostring(value)
end

local function describe(tokens)
    local parts = {}
    for _, token in ipairs(tokens) do
        table.insert(parts, token.kind == "num" and numberText(token.value) or token.value)
    end
    return (table.concat(parts, " "):gsub("%( ", "("):gsub(" %)", ")"))
end

-- 17000, 2.5, 3.33 (rounded to `decimals`), -4. nil for impossible values.
function Riddle.format(value, decimals)
    if value ~= value or value == math.huge or value == -math.huge then
        return nil
    end
    local rounded = math.floor(value + 0.5)
    if math.abs(value - rounded) < 1e-9 then
        if math.abs(rounded) < 1e15 then
            return string.format("%d", rounded)
        end
        return string.format("%.0f", rounded)
    end
    local text = string.format("%." .. tostring(decimals or 2) .. "f", value)
    text = (text:gsub("0+$", ""))
    text = (text:gsub("%.$", ""))
    if text == "-0" then
        text = "0"
    end
    return text
end

-- answer, calculation  or  nil, reason
function Riddle.solve(text, decimals)
    local s = Riddle.normalize(text)
    for i = 1, #s do
        local c = s:sub(i, i)
        local nextChar = s:sub(i + 1, i + 1)
        local before = i > 1 and s:sub(i - 1, i - 1) or " "
        local startsValue = c:match("[%d%(]") or (c == "-" and nextChar:match("[%d%(%.]")) or (c == "." and nextChar:match("%d"))
        if startsValue and not before:match("[%w%.]") then
            local tokens = tokenize(s, i)
            if #tokens >= 3 then
                local value, used, operators = evaluate(tokens)
                if value ~= nil and used == #tokens and operators >= 1 then
                    local answer = Riddle.format(value, decimals)
                    if answer then
                        return answer, describe(tokens)
                    end
                end
            end
        end
    end
    return nil, "no calculation"
end

--[[
    A riddle starts at "THE RIDDLE IS" in an announcement we listen to. The calculation is
    the rest of that text or the next message from the same sender (same label when there is
    no sender name). It is read once the text stopped being typed. If it was still being
    typed after all, the answer is corrected within a few seconds.
]]
local RiddleDetector = {}
RiddleDetector.__index = RiddleDetector

function RiddleDetector.new(opts)
    opts = opts or {}
    return setmetatable({
        patterns = Riddle.compileAll(opts.extraTriggers),
        allowTrigger = opts.allowTrigger or function()
            return true
        end,
        isRelated = opts.isRelated or function(origin, key)
            return origin == key
        end,
        settleMin = opts.settleMin or 0.08,
        settleMax = opts.settleMax or 0.35,
        settleFactor = opts.settleFactor or 3,
        typingDeltaMax = opts.typingDeltaMax or 2,
        waitSeconds = opts.waitSeconds or 120,
        correctionSeconds = opts.correctionSeconds or 3,
        decimals = opts.decimals or 2,
        sources = {},
        session = nil,
        counter = 0,
    }, RiddleDetector)
end

function RiddleDetector:seed(key, rawText)
    local norm = Parser.clean(rawText)
    if norm ~= "" and Riddle.findTrigger(norm:lower(), self.patterns) then
        self.sources[key] = { lastNorm = norm, lastChange = 0, typing = false, pending = false }
    end
end

function RiddleDetector:forget(key)
    self.sources[key] = nil
end

-- The riddle still listening: waiting for its calculation, or just solved (correction window).
function RiddleDetector:_live(now)
    local session = self.session
    if not session then
        return nil
    end
    if session.state == "waiting" and now - session.armedAt <= self.waitSeconds then
        return session
    end
    if session.state == "solved" and now - session.solvedAt <= self.correctionSeconds then
        return session
    end
    return nil
end

function RiddleDetector:_accepts(session, key, norm)
    if session.sender.strict then
        return Parser.afterPrefix(norm, session.sender.lower) ~= nil
    end
    return self.isRelated(session.origin, key, session.armedAt) == true
end

function RiddleDetector:_try(key, src, now, events)
    local session = src.session
    if not session or session ~= self.session then
        return
    end
    local text
    if src.rest then
        text = src.lastNorm:sub(src.rest)
    elseif session.sender.strict then
        text = Parser.afterPrefix(src.lastNorm, session.sender.lower) or ""
    else
        text = src.lastNorm
    end
    local answer, expression = Riddle.solve(text, self.decimals)
    if not answer then
        if session.state == "waiting" and text:find("%d") then
            table.insert(events, { kind = "ignored", session = session.id, source = key, text = src.lastNorm, reason = expression })
        end
        return
    end
    if session.state == "waiting" then
        session.state, session.answer, session.solvedAt = "solved", answer, now
        session.solvedKey, session.solvedNorm = key, src.lastNorm
        table.insert(events, { kind = "solved", session = session.id, source = key, expression = expression, answer = answer, revised = false })
    elseif session.state == "solved" and key == session.solvedKey and now - session.solvedAt <= self.correctionSeconds
        and #src.lastNorm > #session.solvedNorm and src.lastNorm:sub(1, #session.solvedNorm) == session.solvedNorm
        and answer ~= session.answer then
        -- the calculation was still being typed when it was read
        session.answer, session.solvedNorm = answer, src.lastNorm
        table.insert(events, { kind = "solved", session = session.id, source = key, expression = expression, answer = answer, revised = true })
    end
end

function RiddleDetector:feed(key, rawText, now)
    local events = {}
    local norm = Parser.clean(rawText)
    local src = self.sources[key]
    if src and src.lastNorm == norm then
        return events
    end
    local s, e = Riddle.findTrigger(norm:lower(), self.patterns)
    if s and not self.allowTrigger(key, trim(norm:sub(1, s - 1))) then
        s = nil
    end
    if not src then
        if not s and not self:_live(now) then
            return events
        end
        src = { lastNorm = "", lastChange = now, typing = false, pending = false }
        self.sources[key] = src
    end
    local last = src.lastNorm
    local typing = last ~= "" and #norm > #last and (#norm - #last) <= self.typingDeltaMax and norm:sub(1, #last) == last
    if typing then
        local dt = now - src.lastChange
        src.interval = src.interval and (src.interval + dt) / 2 or dt
    end
    src.lastNorm, src.lastChange, src.typing = norm, now, typing
    if s then
        local session = self.session
        local growing = session and session.origin == key and session.state == "waiting"
            and norm:sub(1, #session.triggerNorm) == session.triggerNorm
        if not growing then
            self.counter += 1
            session = {
                id = self.counter,
                origin = key,
                sender = Parser.sender(trim(norm:sub(1, s - 1))),
                armedAt = now,
                state = "waiting",
                triggerNorm = norm,
            }
            self.session = session
            table.insert(events, { kind = "armed", session = session.id, source = key, sender = session.sender.text })
        end
        session.triggerNorm = norm
        src.rest = e + 1
        src.session = session
    else
        local session = self:_live(now)
        if not session or not self:_accepts(session, key, norm) then
            return events
        end
        src.rest = nil
        src.session = session
    end
    if typing then
        src.pending = true
    else
        src.pending = false
        self:_try(key, src, now, events)
    end
    return events
end

function RiddleDetector:tick(now)
    local events = {}
    for key, src in pairs(self.sources) do
        if src.typing and src.pending then
            local settle = math.min(self.settleMax, math.max(self.settleMin, self.settleFactor * (src.interval or self.settleMax)))
            if now - src.lastChange >= settle then
                src.typing, src.pending = false, false
                self:_try(key, src, now, events)
            end
        end
    end
    local session = self.session
    if session and session.state == "waiting" and now - session.armedAt > self.waitSeconds then
        session.state = "expired"
        table.insert(events, { kind = "expired", session = session.id, source = session.origin })
    end
    return events
end

local Tests = {}

function Tests.run()
    local passed, failed, messages = 0, 0, {}
    local function check(name, condition, detail)
        if condition then
            passed += 1
        else
            failed += 1
            table.insert(messages, "FAIL: " .. name .. (detail ~= nil and (" -> " .. tostring(detail)) or ""))
        end
    end
    local function newDetector(need, opts)
        opts = opts or {}
        opts.getWordCount = function()
            return need
        end
        return Detector.new(opts)
    end
    local function kinds(events)
        local out = {}
        for _, e in ipairs(events) do
            table.insert(out, e.kind)
        end
        return table.concat(out, ",")
    end
    local function completes(events)
        local out = {}
        for _, e in ipairs(events) do
            if e.kind == "complete" then
                table.insert(out, e)
            end
        end
        return out
    end
    local function appendAll(target, list)
        for _, e in ipairs(list) do
            table.insert(target, e)
        end
    end

    -- 1. every supported format, names, titles, decoration, rich text, odd spacing
    local variants = {
        "Code is FIRE DRAGON POWER",
        "CODE IS: FIRE DRAGON POWER",
        "USE CODE: FIRE DRAGON POWER",
        "USE CODE : FIRE DRAGON POWER",
        "USE CODE FIRE DRAGON POWER",
        "Use code FIRE DRAGON POWER",
        "NEW CODE: FIRE DRAGON POWER",
        "NEW CODE IS FIRE DRAGON POWER",
        "new code is: FIRE DRAGON POWER",
        "use code is FIRE DRAGON POWER",
        "use   CODE:    FIRE   DRAGON   POWER",
        "JumpScare: USE CODE: FIRE DRAGON POWER",
        "JumpScare USE CODE : FIRE DRAGON POWER",
        "JumpScare \226\128\148 USE CODE : FIRE DRAGON POWER",
        '<font color="#ff00ff">JumpScare</font>: <b>USE CODE :</b> FIRE DRAGON POWER',
        "[VIP] Player123: Code is FIRE DRAGON POWER",
        "The code is FIRE DRAGON POWER guys",
        "USE CODE: FIRE DRAGON POWER !!! \240\159\148\165\240\159\148\165",
        "USE CODE: \240\159\148\165 FIRE DRAGON POWER",
        "USE\194\160CODE:\194\160FIRE DRAGON POWER",
        "USE CODE:FIRE DRAGON POWER",
        "USE CODE: FIRE\226\128\139 DRAGON POWER",
        "\n USE CODE:\n FIRE DRAGON POWER \n",
    }
    for _, text in ipairs(variants) do
        local d = newDetector(3)
        local found = completes(d:feed("L", text, 0))
        check("format: " .. text, #found == 1 and found[1].code == "FIRE DRAGON POWER", found[1] and found[1].code or "no code")
    end

    do -- letter case is kept for submission, matching is case-insensitive
        local d = newDetector(3)
        local found = completes(d:feed("L", "uSe CoDe: fire dragon power", 0))
        check("case-insensitive trigger, code keeps its case", #found == 1 and found[1].code == "fire dragon power")
    end

    -- 2. the bug class from the report: spawn / normal text never becomes a code
    local noise = {
        "Brainrot has spawned",
        "A Secret Brainrot has spawned!",
        "Brainrot Code has spawned",
        "Welcome to the game",
        "$1078/s",
        "Decode is FIRE DRAGON POWER",
        "Barcode is FIRE DRAGON POWER",
        "Use the codes menu",
        "",
    }
    for _, text in ipairs(noise) do
        local d = newDetector(3)
        check("noise ignored: " .. text, kinds(d:feed("L", text, 0)) == "" and next(d.sources) == nil)
    end

    do -- a spawn text first, then the very first real announcement on the same label
        local d = newDetector(3)
        d:feed("L", "Brainrot has spawned", 0)
        local found = completes(d:feed("L", "USE CODE: FIRE DRAGON POWER", 1))
        check("first announcement after a spawn text on the same label", #found == 1 and found[1].code == "FIRE DRAGON POWER")
        check("spawn text after a code does nothing", kinds(d:feed("L", "Brainrot has spawned", 2)) == "")
    end

    -- 3. the announcement from the screenshot: trigger without words, then words arrive
    do
        local d = newDetector(3)
        check("'USE CODE :' arms with no words", kinds(d:feed("L", "JumpScare \226\128\148 USE CODE :", 0)) == "armed")
        local e2 = d:feed("L", "JumpScare \226\128\148 USE CODE : FIRE", 1)
        check("first word shown immediately", kinds(e2) == "word" and e2[1].word == "FIRE" and #e2[1].words == 1)
        local e3 = d:feed("L", "JumpScare \226\128\148 USE CODE : FIRE DRAGON", 2)
        check("second word shown immediately", kinds(e3) == "word" and #e3[1].words == 2 and e3[1].words[2] == "DRAGON")
        local e4 = d:feed("L", "JumpScare \226\128\148 USE CODE : FIRE DRAGON POWER", 3)
        check("third word completes the code", kinds(e4) == "word,complete" and e4[2].code == "FIRE DRAGON POWER" and not e4[2].duplicate)
        check("identical text again does nothing", kinds(d:feed("L", "JumpScare \226\128\148 USE CODE : FIRE DRAGON POWER", 4)) == "")
        check("decoration after a finished code does nothing", kinds(d:feed("L", "JumpScare \226\128\148 USE CODE : FIRE DRAGON POWER !!!", 5)) == "")
    end

    -- 4. incomplete announcements are never completed with unrelated text
    do
        local d = newDetector(3)
        d:feed("L", "USE CODE: FIRE DRAGON", 0)
        local e = d:feed("L", "Brainrot has spawned", 1)
        check("unrelated text on the same label is not a word", kinds(e) == "ignored" and #completes(e) == 0, kinds(e))
        local found = completes(d:feed("L", "USE CODE: ICE LION KING", 2))
        check("next code is not mixed with the old one", #found == 1 and found[1].code == "ICE LION KING")
    end
    do
        local d = newDetector(3)
        d:feed("L", "USE CODE: FIRE DRAGON", 0)
        local e = d:feed("L", "USE CODE: ICE LION KING", 1)
        check("replaced announcement aborts then restarts", kinds(e):find("^abort,armed") ~= nil)
        local found = completes(e)
        check("replaced announcement yields only its own words", #found == 1 and found[1].code == "ICE LION KING")
    end
    do
        local d = newDetector(3)
        local e = d:feed("L", "USE CODE: FIRE DRAGON", 0)
        check("two words stay incomplete", #completes(e) == 0)
    end

    -- 5. several sources at once keep separate state
    do
        local d = newDetector(3)
        local all = {}
        appendAll(all, d:feed("A", "USE CODE: FIRE", 0))
        appendAll(all, d:feed("B", "NEW CODE: ICE", 0))
        appendAll(all, d:feed("A", "USE CODE: FIRE DRAGON", 0))
        appendAll(all, d:feed("B", "NEW CODE: ICE LION", 0))
        appendAll(all, d:feed("A", "USE CODE: FIRE DRAGON POWER", 0))
        appendAll(all, d:feed("B", "NEW CODE: ICE LION KING", 0))
        local found = completes(all)
        check("interleaved sources complete separately", #found == 2 and found[1].code == "FIRE DRAGON POWER" and found[2].code == "ICE LION KING")
    end
    do
        local d = newDetector(3)
        local all = {}
        for i = 1, 6 do
            appendAll(all, d:feed("S" .. i, "USE CODE: W" .. i .. " X" .. i .. " Y" .. i, 0))
        end
        local found = completes(all)
        check("six announcements at the same instant", #found == 6 and found[6].code == "W6 X6 Y6" and not found[3].duplicate)
    end

    -- 6. duplicates and old text
    do
        local d = newDetector(3)
        local first = completes(d:feed("A", "USE CODE: FIRE DRAGON POWER", 0))
        local mirror = completes(d:feed("B", "USE CODE: FIRE DRAGON POWER", 0.1))
        check("mirrored label is flagged duplicate", first[1].duplicate == false and mirror[1].duplicate == true)
        d:feed("A", "", 5)
        local again = completes(d:feed("A", "USE CODE: FIRE DRAGON POWER", 10))
        check("re-announcement inside the window is duplicate", again[1] and again[1].duplicate == true)
        d:feed("A", "", 100)
        local late = completes(d:feed("A", "USE CODE: FIRE DRAGON POWER", 200))
        check("re-announcement after the window is allowed again", late[1] and late[1].duplicate == false)
    end
    do
        local d = newDetector(3)
        d:seed("OLD", "USE CODE: OLD CODE HERE")
        check("seeded old text is not reported", kinds(d:feed("OLD", "USE CODE: OLD CODE HERE", 0)) == "")
        local found = completes(d:feed("OLD", "USE CODE: NEW STUFF HERE", 1))
        check("new text on a seeded label is reported", #found == 1 and found[1].code == "NEW STUFF HERE")
    end

    -- 7. SUBMIT AFTER WORDS
    do
        local d2 = newDetector(2)
        local c2 = completes(d2:feed("L", "USE CODE: FIRE DRAGON POWER", 0))
        check("need 2 takes the first two words", #c2 == 1 and c2[1].code == "FIRE DRAGON")
        local d1 = newDetector(1)
        local c1 = completes(d1:feed("L", "USE CODE: FIRE DRAGON POWER", 0))
        check("need 1 takes the first word", #c1 == 1 and c1[1].code == "FIRE")
        local d4 = newDetector(4)
        check("need 4 with three words stays open", #completes(d4:feed("L", "USE CODE: FIRE DRAGON POWER", 0)) == 0)
        local c4 = completes(d4:feed("L", "USE CODE: FIRE DRAGON POWER NOW", 1))
        check("need 4 completes with the fourth word", #c4 == 1 and c4[1].code == "FIRE DRAGON POWER NOW")
    end

    -- 8. two announcements inside one text are not mixed
    do
        local d = newDetector(3)
        local found = completes(d:feed("L", "USE CODE: AAA BBB CCC NEW CODE: DDD EEE FFF", 0))
        check("first announcement wins", #found == 1 and found[1].code == "AAA BBB CCC")
        local d2 = newDetector(3)
        check("words after a second trigger are not borrowed", #completes(d2:feed("L", "USE CODE: AAA BBB NEW CODE: DDD EEE FFF", 0)) == 0)
    end

    -- 9. typewriter text: a half typed word is never submitted
    do
        local d = newDetector(3)
        local text = "USE CODE: FIRE DRAGON POWER"
        local all, t = {}, 0
        for i = 1, #text do
            t += 0.03
            appendAll(all, d:feed("T", text:sub(1, i), t))
            appendAll(all, d:tick(t))
        end
        check("typewriter: nothing completes while typing", #completes(all) == 0, kinds(all))
        check("typewriter: nothing completes before the text settles", #d:tick(t + 0.05) == 0)
        appendAll(all, d:tick(t + 0.5))
        local found = completes(all)
        check("typewriter: completes once settled", #found == 1 and found[1].code == "FIRE DRAGON POWER")
        local words = {}
        for _, e in ipairs(all) do
            if e.kind == "word" then
                table.insert(words, e.word)
            end
        end
        check("typewriter: only whole words were ever reported", table.concat(words, ",") == "FIRE,DRAGON,POWER", table.concat(words, ","))
    end
    do
        local d = newDetector(3)
        local text = "USE CODE: FIRE DRAGON POW"
        local all, t = {}, 0
        for i = 1, #text do
            t += 0.03
            appendAll(all, d:feed("T", text:sub(1, i), t))
        end
        appendAll(all, d:feed("T", "Brainrot has spawned", t + 0.1))
        appendAll(all, d:tick(t + 1))
        check("typewriter interrupted: no code from a partial word", #completes(all) == 0)
    end

    -- 10. settings
    do
        local defaults = { AutoSubmit = true, SubmitAfterWords = 3 }
        local s = SettingsLogic.sanitize(nil, defaults)
        check("settings default", s.AutoSubmit == true and s.SubmitAfterWords == 3)
        s = SettingsLogic.sanitize({ AutoSubmit = false, SubmitAfterWords = 99 }, defaults)
        check("settings clamp high", s.AutoSubmit == false and s.SubmitAfterWords == 6)
        s = SettingsLogic.sanitize({ SubmitAfterWords = 0 }, defaults)
        check("settings clamp low", s.SubmitAfterWords == 1)
        s = SettingsLogic.sanitize({ AutoSubmit = "yes", SubmitAfterWords = "4" }, defaults)
        check("settings reject wrong types", s.AutoSubmit == true and s.SubmitAfterWords == 3)
        s = SettingsLogic.sanitize({ SubmitAfterWords = 0 / 0 }, defaults)
        check("settings reject NaN", s.SubmitAfterWords == 3)
        check("settings riddle default on", s.RiddleAuto == true)
        s = SettingsLogic.sanitize({ RiddleAuto = false }, defaults)
        check("settings riddle off kept", s.RiddleAuto == false)
    end

    -- 11. matching the game's CODES window texts
    do
        check("gui: rich text button", GuiText.matchesExact('<font color="#fff"><b>Valider</b></font> ', { "valider" }))
        check("gui: exact only", not GuiText.matchesExact("Validerr", { "valider" }))
        check("gui: HUD label", GuiText.matchesExact("Codes", { "codes" }))
        check("gui: title sentence is not a button", not GuiText.matchesExact("Redeem codes from JumpScare here", { "codes" }))
        check("gui: placeholder hint", GuiText.contains("Code ici...", { "code" }))
        check("gui: chat box is not the code box", not GuiText.contains("To chat click here or press / key", { "code" }))
        check("gui: empty text", not GuiText.matchesExact("", { "x" }) and not GuiText.contains("", { "code" }))
        check("gui: decoration around a word", GuiText.matchesExact("Codes!", { "codes" }) and GuiText.matchesExact("[X]", { "x" }))
    end

    -- 12. which button a label belongs to
    do
        local hud = {
            { x = 10, y = 200, w = 70, h = 70 }, -- inventory icon (above)
            { x = 10, y = 290, w = 70, h = 70 }, -- ticket icon
            { x = 0, y = 0, w = 1920, h = 1080 }, -- full-screen click catcher
        }
        local i, how = GuiPick.nearest(45, 370, hud, 70, 360, 120) -- "Codes" label under the ticket
        check("pick: label below its icon", i == 2 and how == "near", tostring(i))
        i, how = GuiPick.nearest(45, 340, hud, 70, 360, 120)
        check("pick: label on its icon", i == 2 and how == "under", tostring(i))
        local window = {
            { x = 600, y = 300, w = 600, h = 350 }, -- whole window made of a button
            { x = 740, y = 560, w = 320, h = 45 }, -- green Valider button
        }
        i = GuiPick.nearest(900, 582, window, 75, 600, 150)
        check("pick: smallest button under the label, never the window", i == 2, tostring(i))
        check("pick: nothing close enough", GuiPick.nearest(900, 900, hud, 70, 360, 120) == nil)
    end

    -- 13. the game's answers are not codes
    do
        local words = { "invalid", "expired", "already", "redeemed", "not", "valid" }
        check("reply: one word", GuiText.looksLikeReply("invalid", words))
        check("reply: two words", GuiText.looksLikeReply("already redeemed", words))
        check("reply: a real code", not GuiText.looksLikeReply("WELOVEJUMPSCARE", words))
        check("reply: mixed", not GuiText.looksLikeReply("FIRE DRAGON POWER", words))
        check("reply: empty", not GuiText.looksLikeReply("", words))
    end

    -- 16. riddles: the calculation is solved, nothing else is
    local function solvedOf(events)
        local out = {}
        for _, e in ipairs(events) do
            if e.kind == "solved" then
                table.insert(out, e)
            end
        end
        return out
    end
    do
        local cases = {
            { "12000 + 5000", "17000" },
            { "What is 12,000 + 5,000?", "17000" },
            { "(12000 + 5000) x 2", "34000" },
            { "12000 + 5000 x 2", "22000" },
            { "7 times 6", "42" },
            { "10 / 4", "2.5" },
            { "10 / 3", "3.33" },
            { "2^10", "1024" },
            { "2 ** 3", "8" },
            { "1.5k + 500", "2000" },
            { "5 - -3", "8" },
            { "12000 + 5000 = ?", "17000" },
            { "1st riddle: 12+5", "17" },
            { "12000 \226\136\146 5000", "7000" },
            { "6 \195\183 3", "2" },
            { "4 \195\151 5", "20" },
            { "100 minus 1", "99" },
            { "3 * (2 + 4) - 1", "17" },
            { "50 divided by 2", "25" },
        }
        for _, case in ipairs(cases) do
            local answer = Riddle.solve(case[1], 2)
            check("riddle: " .. case[1], answer == case[2], answer)
        end
        for _, text in ipairs({ "100 / 0", "lets lock in", "3 2 1", "12 +", "WE LOVE JUMPSCARE", "2x + 3", "Code 5", "" }) do
            check("not a calculation: " .. text, Riddle.solve(text, 2) == nil)
        end
        local patterns = Riddle.compileAll()
        for _, text in ipairs({ "THE RIDDLE IS", "riddle is", "RIDDLEE ISS", "Riddle iz", "RIDDLE:", "the riddle is:" }) do
            check("riddle trigger: " .. text, Riddle.findTrigger(text:lower(), patterns) ~= nil)
        end
        for _, text in ipairs({ "riddles are fun", "the riddler", "CODE IS", "middle is" }) do
            check("not a riddle trigger: " .. text, Riddle.findTrigger(text:lower(), patterns) == nil)
        end
    end
    do -- trigger and calculation in one message
        local r = RiddleDetector.new()
        local solved = solvedOf(r:feed("L", "JumpScare: THE RIDDLE IS 12000 + 5000", 0))
        check("riddle in one message", #solved == 1 and solved[1].answer == "17000", solved[1] and solved[1].answer)
    end
    do -- calculation in the next message, other texts skipped
        local r = RiddleDetector.new()
        local all = {}
        appendAll(all, r:feed("L", "JumpScare: THE RIDDLE IS", 0))
        appendAll(all, r:feed("L", "JumpScare: get ready", 1))
        appendAll(all, r:feed("X", "12000 + 9", 1.5))
        appendAll(all, r:feed("L", "JumpScare: 12000 + 5000", 2))
        local solved = solvedOf(all)
        check("riddle in the next message", #solved == 1 and solved[1].answer == "17000", solved[1] and solved[1].answer)
    end
    do -- no sender name: the same label
        local r = RiddleDetector.new()
        local all = {}
        appendAll(all, r:feed("L", "RIDDLE IS:", 0))
        appendAll(all, r:feed("L", "7 x 8", 1))
        local solved = solvedOf(all)
        check("riddle without sender", #solved == 1 and solved[1].answer == "56", solved[1] and solved[1].answer)
    end
    do -- typed letter by letter: only the full calculation
        local r = RiddleDetector.new()
        local all, t = {}, 0
        appendAll(all, r:feed("L", "JumpScare: RIDDLE IS:", t))
        local message = "JumpScare: 12000 + 5000"
        t = 1
        appendAll(all, r:feed("L", "", t))
        for i = 1, #message do
            t += 0.03
            appendAll(all, r:feed("L", message:sub(1, i), t))
            appendAll(all, r:tick(t))
        end
        appendAll(all, r:tick(t + 0.5))
        local solved = solvedOf(all)
        check("typed riddle: one full answer", #solved == 1 and solved[1].answer == "17000", solved[1] and solved[1].answer)
    end
    do -- a pause while typing: early answer, then corrected
        local r = RiddleDetector.new()
        local all, t = {}, 0
        appendAll(all, r:feed("L", "JumpScare: THE RIDDLE IS", t))
        local message = "JumpScare: 12000 + 5000"
        local pauseAfter = #"JumpScare: 12000 + 5"
        t = 1
        for i = 1, #message do
            t += 0.03
            if i == pauseAfter + 1 then
                t += 0.5
                appendAll(all, r:tick(t))
            end
            appendAll(all, r:feed("L", message:sub(1, i), t))
            appendAll(all, r:tick(t))
        end
        appendAll(all, r:tick(t + 0.5))
        local solved = solvedOf(all)
        check("paused riddle: early answer", solved[1] and solved[1].answer == "12005", solved[1] and solved[1].answer)
        check("paused riddle: corrected", solved[2] and solved[2].answer == "17000" and solved[2].revised, solved[2] and solved[2].answer)
    end
    do -- only the owner
        local r = RiddleDetector.new({
            allowTrigger = function(_, prefix)
                return prefix:lower():find("jumpscare", 1, true) ~= nil
            end,
        })
        check("riddle from someone else ignored", #r:feed("L", "Bob: the riddle is 1 + 1", 0) == 0)
        check("riddle from the owner", #solvedOf(r:feed("L", "JumpScare: the riddle is 1 + 1", 1)) == 1)
    end
    do -- nothing comes
        local r = RiddleDetector.new({ waitSeconds = 30 })
        r:feed("L", "JumpScare: THE RIDDLE IS", 0)
        check("riddle waits", #r:tick(10) == 0)
        local expired = r:tick(40)
        check("riddle expires", expired[1] ~= nil and expired[1].kind == "expired")
        check("calculation after expiry ignored", #solvedOf(r:feed("L", "JumpScare: 1 + 1", 41)) == 0)
    end

    -- 15. every way the owner says it, never the name, never other texts
    do
        local said = { "CODE IS", "USE CODE", "THE CODE IS", "START CODE", "CODE ISS", "CODEE IS", "BRO THE CODE IS",
            "OK THE CODE IS", "THEE CODEE ISS", "WRITE THIS CODE", "the code is:", "Code iz", "USE CODE IS" }
        for _, phrase in ipairs(said) do
            local d = newDetector(3)
            local found = completes(d:feed("L", "JumpScare: " .. phrase .. " WE LOVE JUMPSCARE", 0))
            check("said: " .. phrase, #found == 1 and found[1].code == "WE LOVE JUMPSCARE", found[1] and found[1].code or "no code")
        end
        local notSaid = { "DRAGON CODES ?", "lets lock in...", "CELESTIAL CODE", "the code isn't ready", "Decode is WE",
            "Barcode iss WE", "codes is WE", "use codes WE" }
        for _, text in ipairs(notSaid) do
            local d = newDetector(3)
            check("not a trigger: " .. text, kinds(d:feed("L", "JumpScare: " .. text, 0)) == "")
        end
    end
    do -- words before the trigger stay out of the sender: "JumpScare: BRO THE CODE IS"
        local d = newDetector(3)
        local all = {}
        appendAll(all, d:feed("L", "JumpScare: BRO THE CODE IS", 0))
        appendAll(all, d:feed("L", "JumpScare: WE", 1))
        appendAll(all, d:feed("L", "JumpScare: LOVE", 2))
        appendAll(all, d:feed("L", "JumpScare: JUMPSCARE", 3))
        local found = completes(all)
        check("sender is only the name", #found == 1 and found[1].code == "WE LOVE JUMPSCARE", found[1] and found[1].code)
    end
    do -- one word per message: his chatter after the trigger is not the code
        local d = newDetector(3, { oneWordPerMessage = true })
        local all = {}
        for i, message in ipairs({ "THE CODE IS", "lets lock in...", "WE", "get ready guys", "LOVE", "JUMPSCARE" }) do
            appendAll(all, d:feed("L", "JumpScare: " .. message, i))
        end
        local found = completes(all)
        check("one word per message", #found == 1 and found[1].code == "WE LOVE JUMPSCARE", found[1] and found[1].code)
    end
    do -- only the owner's announcements arm
        local d = newDetector(3, {
            allowTrigger = function(_, prefix)
                return prefix:lower():find("jumpscare", 1, true) ~= nil
            end,
        })
        check("game message ignored", kinds(d:feed("Bottom", "Code is SOLD OUT", 0)) == "" and next(d.sources) == nil)
        check("another player ignored", kinds(d:feed("Top", "Bob: the code is FREE", 1)) == "")
        local found = completes(d:feed("Top", "JumpScare: CODE IS WE LOVE JUMPSCARE", 2))
        check("owner announcement arms", #found == 1 and found[1].code == "WE LOVE JUMPSCARE", found[1] and found[1].code)
    end

    -- 14. the owner gives the words one message at a time
    local DASH = " \226\128\148 "
    do -- same label, each message replaces the last
        local d = newDetector(3)
        local all = {}
        appendAll(all, d:feed("L", "JumpScare" .. DASH .. "USE CODE :", 0))
        appendAll(all, d:feed("L", "JumpScare" .. DASH .. "WE", 2))
        local e = d:feed("L", "JumpScare" .. DASH .. "LOVE", 4)
        appendAll(all, e)
        check("word by word: second word arrives", kinds(e) == "word" and e[1].words[2] == "LOVE", kinds(e))
        appendAll(all, d:feed("L", "JumpScare" .. DASH .. "JUMPSCARE", 6))
        local found = completes(all)
        check("word by word: code complete", #found == 1 and found[1].code == "WE LOVE JUMPSCARE", found[1] and found[1].code)
    end
    do -- a new label for every message
        local d = newDetector(3)
        local all = {}
        appendAll(all, d:feed("M1", "JumpScare" .. DASH .. "USE CODE :", 0))
        appendAll(all, d:feed("M2", "JumpScare" .. DASH .. "WE", 1))
        appendAll(all, d:feed("M3", "JumpScare" .. DASH .. "LOVE", 2))
        appendAll(all, d:feed("M4", "JumpScare" .. DASH .. "JUMPSCARE", 3))
        local found = completes(all)
        check("word by word: new label per message", #found == 1 and found[1].code == "WE LOVE JUMPSCARE", found[1] and found[1].code)
    end
    do -- first word in the trigger message, the rest after
        local d = newDetector(3)
        local all = {}
        appendAll(all, d:feed("L", "JumpScare" .. DASH .. "USE CODE : WE", 0))
        appendAll(all, d:feed("L", "JumpScare" .. DASH .. "LOVE", 1))
        appendAll(all, d:feed("L", "JumpScare" .. DASH .. "JUMPSCARE", 2))
        local found = completes(all)
        check("word by word: first word with the trigger", #found == 1 and found[1].code == "WE LOVE JUMPSCARE", found[1] and found[1].code)
    end
    do -- game texts in between never become words
        local d = newDetector(3)
        local all = {}
        appendAll(all, d:feed("L", "JumpScare" .. DASH .. "USE CODE :", 0))
        appendAll(all, d:feed("L", "A Secret Brainrot has spawned!", 1))
        appendAll(all, d:feed("X", "$1078/s", 1.5))
        appendAll(all, d:feed("L", "JumpScare" .. DASH .. "WE", 2))
        appendAll(all, d:feed("Y", "Brainrot has spawned", 2.5))
        appendAll(all, d:feed("L", "JumpScare" .. DASH .. "LOVE", 3))
        appendAll(all, d:feed("L", "JumpScare" .. DASH .. "JUMPSCARE", 4))
        local found = completes(all)
        check("word by word: game texts skipped", #found == 1 and found[1].code == "WE LOVE JUMPSCARE", found[1] and found[1].code)
    end
    do -- the owner's name on other labels (leaderboard, base sign) is not his message
        local d = newDetector(3)
        local all = {}
        appendAll(all, d:feed("L", "JumpScare" .. DASH .. "USE CODE :", 0))
        appendAll(all, d:feed("Board", "JumpScare 1,234", 0.5))
        appendAll(all, d:feed("Sign", "JumpScare's Base", 0.7))
        appendAll(all, d:feed("L", "JumpScare" .. DASH .. "WE", 1))
        appendAll(all, d:feed("L", "JumpScare" .. DASH .. "LOVE", 2))
        appendAll(all, d:feed("L", "JumpScare" .. DASH .. "JUMPSCARE", 3))
        local found = completes(all)
        check("word by word: owner name elsewhere ignored", #found == 1 and found[1].code == "WE LOVE JUMPSCARE", found[1] and found[1].code)
    end
    do -- the owner's chatter between the words
        local d = newDetector(3, { noiseWords = { "word", "next" } })
        local all = {}
        for i, message in ipairs({ "USE CODE :", "first word:", "WE", "next word in 5 seconds", "LOVE", "ready?", "JUMPSCARE" }) do
            appendAll(all, d:feed("L", "JumpScare" .. DASH .. message, i))
        end
        local found = completes(all)
        check("word by word: chatter skipped", #found == 1 and found[1].code == "WE LOVE JUMPSCARE", found[1] and found[1].code)
    end
    do -- every message typed letter by letter: a half word is never taken
        local d = newDetector(3)
        local all, t = {}, 0
        appendAll(all, d:feed("L", "JumpScare" .. DASH .. "USE CODE :", t))
        for _, word in ipairs({ "WE", "LOVE", "JUMPSCARE" }) do
            local message = "JumpScare" .. DASH .. word
            t += 1
            appendAll(all, d:feed("L", "", t))
            for i = 1, #message do
                t += 0.03
                appendAll(all, d:feed("L", message:sub(1, i), t))
                appendAll(all, d:tick(t))
            end
            t += 0.5
            appendAll(all, d:tick(t))
        end
        local words = {}
        for _, e in ipairs(all) do
            if e.kind == "word" then
                table.insert(words, e.word)
            end
        end
        check("word by word typed: whole words only", table.concat(words, ",") == "WE,LOVE,JUMPSCARE", table.concat(words, ","))
        local found = completes(all)
        check("word by word typed: complete", #found == 1 and found[1].code == "WE LOVE JUMPSCARE", found[1] and found[1].code)
    end
    do -- a pause inside the last word: sent early, then corrected
        local d = newDetector(3)
        local all, t = {}, 3
        appendAll(all, d:feed("L", "JumpScare" .. DASH .. "USE CODE :", 0))
        appendAll(all, d:feed("L", "JumpScare" .. DASH .. "WE", 1))
        appendAll(all, d:feed("L", "JumpScare" .. DASH .. "LOVE", 2))
        appendAll(all, d:feed("L", "", t))
        local message = "JumpScare" .. DASH .. "JUMPSCARE"
        local pauseAfter = #("JumpScare" .. DASH .. "JUMP")
        for i = 1, #message do
            t += 0.03
            if i == pauseAfter + 1 then
                t += 0.5
                appendAll(all, d:tick(t))
            end
            appendAll(all, d:feed("L", message:sub(1, i), t))
            appendAll(all, d:tick(t))
        end
        appendAll(all, d:tick(t + 0.5))
        local found = completes(all)
        check("paused word: early code", found[1] and found[1].code == "WE LOVE JUMP", found[1] and found[1].code)
        check("paused word: corrected code", found[2] and found[2].code == "WE LOVE JUMPSCARE" and found[2].revised, found[2] and found[2].code)
    end
    do -- a shadow copy of the label (outline / drop shadow)
        local d = newDetector(3)
        local all = {}
        for i, word in ipairs({ "USE CODE :", "WE", "LOVE", "JUMPSCARE" }) do
            appendAll(all, d:feed("Main", "JumpScare" .. DASH .. word, i))
            appendAll(all, d:feed("Shadow", "JumpScare" .. DASH .. word, i))
        end
        local real = {}
        for _, f in ipairs(completes(all)) do
            if not f.duplicate then
                table.insert(real, f)
            end
        end
        check("shadow label: one code, words not doubled", #real == 1 and real[1].code == "WE LOVE JUMPSCARE", real[1] and real[1].code)
    end
    do -- a new label per message, each with a shadow copy
        local d = newDetector(3)
        local all = {}
        appendAll(all, d:feed("T", "JumpScare" .. DASH .. "USE CODE :", 0))
        appendAll(all, d:feed("Ts", "JumpScare" .. DASH .. "USE CODE :", 0))
        for i, word in ipairs({ "WE", "LOVE", "JUMPSCARE" }) do
            appendAll(all, d:feed("W" .. i, "JumpScare" .. DASH .. word, i))
            appendAll(all, d:feed("W" .. i .. "s", "JumpScare" .. DASH .. word, i))
        end
        local real = {}
        for _, f in ipairs(completes(all)) do
            if not f.duplicate then
                table.insert(real, f)
            end
        end
        check("new labels with shadows: words not doubled", #real == 1 and real[1].code == "WE LOVE JUMPSCARE", real[1] and real[1].code)
    end
    do -- no sender name: trigger label or new labels next to it, code-like words only
        local related = { N1 = true, N2 = true }
        local d = newDetector(3, {
            noiseWords = { "spawned" },
            isRelated = function(origin, key)
                return origin == key or related[key] == true
            end,
        })
        local all = {}
        appendAll(all, d:feed("L", "USE CODE :", 0))
        appendAll(all, d:feed("L", "WE", 1))
        appendAll(all, d:feed("Timer", "00:59", 1.5))
        appendAll(all, d:feed("N1", "$1078/s", 2))
        appendAll(all, d:feed("N1", "LOVE", 2.5))
        appendAll(all, d:feed("N2", "Brainrot spawned", 3))
        appendAll(all, d:feed("N2", "JUMPSCARE", 4))
        local found = completes(all)
        check("no sender: only code words from related labels", #found == 1 and found[1].code == "WE LOVE JUMPSCARE", found[1] and found[1].code)
    end
    do -- one-word code
        local d = newDetector(1)
        local all = {}
        appendAll(all, d:feed("L", "JumpScare" .. DASH .. "CODE IS:", 0))
        appendAll(all, d:feed("L", "JumpScare" .. DASH .. "WELOVEJUMPSCARE", 1))
        local found = completes(all)
        check("one word after CODE IS:", #found == 1 and found[1].code == "WELOVEJUMPSCARE", found[1] and found[1].code)
    end
    do -- words stop coming
        local d = newDetector(3, { continueSeconds = 30 })
        d:feed("L", "JumpScare" .. DASH .. "USE CODE :", 0)
        d:feed("L", "JumpScare" .. DASH .. "WE", 1)
        check("waits for the next word", kinds(d:tick(20)) == "")
        check("gives up after the timeout", kinds(d:tick(40)) == "abort")
        check("a word after the timeout is not used", #completes(d:feed("L", "JumpScare" .. DASH .. "LOVE", 41)) == 0)
    end

    return passed, failed, messages
end
--[[ DETECTOR_END ]]
    return Parser, Detector, SettingsLogic, GuiText, GuiPick, Riddle, RiddleDetector, Tests
end)()

--------------------------------------------------------------------------------
-- Maid
--------------------------------------------------------------------------------

local Maid = {}
Maid.__index = Maid

function Maid.new()
    return setmetatable({ tasks = {} }, Maid)
end

function Maid:Give(item)
    table.insert(self.tasks, item)
    return item
end

function Maid:Clean()
    local tasks = self.tasks
    self.tasks = {}
    for _, item in ipairs(tasks) do
        local kind = typeof(item)
        if kind == "RBXScriptConnection" then
            item:Disconnect()
        elseif kind == "Instance" then
            pcall(item.Destroy, item)
        elseif kind == "function" then
            pcall(item)
        end
    end
end

--------------------------------------------------------------------------------
-- Runtime state, settings, log
--------------------------------------------------------------------------------

local masterMaid = Maid.new()
local unloaded = false
local Unload

local function loadStoredSettings()
    if type(env.__FCR_Settings) == "table" then
        return env.__FCR_Settings
    end
    if isfile and readfile then
        local ok, decoded = pcall(function()
            if isfile(Config.SettingsFile) then
                return HttpService:JSONDecode(readfile(Config.SettingsFile))
            end
            return nil
        end)
        if ok then
            return decoded
        end
    end
    return nil
end

local Prefs = SettingsLogic.sanitize(loadStoredSettings(), Config.Defaults)

local function savePrefs()
    env.__FCR_Settings = table.clone(Prefs)
    if writefile then
        pcall(function()
            writefile(Config.SettingsFile, HttpService:JSONEncode(Prefs))
        end)
    end
end

local Display = {
    words = {},
    need = Prefs.SubmitAfterWords,
    sessionId = nil,
    headline = "WATCHING FOR CODES",
    status = "WATCHING",
    statusColor = Theme.Muted,
    result = "",
    code = "",
    lastAdded = nil,
}

local Ui = {
    refresh = function() end,
    refreshLog = function() end,
    setCodeBox = function() end,
    flash = function() end,
    refreshRiddle = function() end,
}

local LogLines = {}
local function log(text)
    table.insert(LogLines, os.date("%H:%M:%S") .. "  " .. text)
    while #LogLines > 80 do
        table.remove(LogLines, 1)
    end
    Ui.refreshLog()
end

local lastError = nil
local function reportError(where, err)
    lastError = where .. ": " .. tostring(err)
    log("ERROR " .. lastError)
end

local function setStatus(text, color)
    Display.status = text
    Display.statusColor = color or Theme.Muted
end

local function describe(value)
    if type(value) == "table" then
        local ok, encoded = pcall(HttpService.JSONEncode, HttpService, value)
        return ok and encoded or tostring(value)
    end
    return tostring(value)
end

local function resolvePath(path)
    if type(path) ~= "table" or #path == 0 then
        return nil
    end
    local current = game
    for _, name in ipairs(path) do
        local nextInstance = current:FindFirstChild(name)
        if not nextInstance and current == game then
            local ok, service = pcall(game.GetService, game, name)
            nextInstance = ok and service or nil
        end
        if not nextInstance then
            return nil
        end
        current = nextInstance
    end
    return current
end

--------------------------------------------------------------------------------
-- The game's CODES window
--------------------------------------------------------------------------------

local playerGui = LocalPlayer:WaitForChild("PlayerGui")
local ownGui = nil
local GuiCfg = Config.GameProfile.Gui
local lastCodesWindow = nil -- labels inside the CODES window are never read as announcements
local lastPress = "none yet"
local replyGuardUntil = 0 -- right after a submit, "code is invalid"-style replies are not re-sent
local mouseCache = nil -- { backend, offset } that reached a button last time
local mouseMisses = 0 -- verified clicks in a row where no virtual mouse reached the button
local detector -- created in "Detection wiring"

local okVirtualUser, VirtualUser = pcall(game.GetService, game, "VirtualUser")

local function isOwn(inst)
    return ownGui ~= nil and inst:IsDescendantOf(ownGui)
end

local function resolveGuiPath(path)
    if type(path) ~= "table" or #path == 0 then
        return nil
    end
    local current = playerGui
    for _, name in ipairs(path) do
        current = current:FindFirstChild(name)
        if not current then
            return nil
        end
    end
    return current
end

-- Lua source of a path under PlayerGui, ready to paste into Config.GameProfile.Gui.
local function pathFromPlayerGui(inst)
    local parts = {}
    local node = inst
    while node and node ~= playerGui do
        table.insert(parts, 1, string.format("%q", node.Name))
        node = node.Parent
    end
    return "{ " .. table.concat(parts, ", ") .. " }"
end

-- Visible all the way up to PlayerGui, inside an enabled ScreenGui.
local function isOnScreen(gui)
    local node = gui
    while node and node ~= playerGui do
        if node:IsA("GuiObject") and not node.Visible then
            return false
        end
        if node:IsA("LayerCollector") and not node.Enabled then
            return false
        end
        node = node.Parent
    end
    return node == playerGui
end

local function guiInset()
    local ok, inset = pcall(function()
        return (GuiService:GetGuiInset())
    end)
    if ok and typeof(inset) == "Vector2" then
        return inset
    end
    return Vector2.zero
end

local function centerOf(gui)
    return gui.AbsolutePosition + gui.AbsoluteSize / 2
end

local function rectOf(gui)
    local p, s = gui.AbsolutePosition, gui.AbsoluteSize
    return { x = p.X, y = p.Y, w = s.X, h = s.Y }
end

-- Owner name as a whole word in the text ("JumpScare:" yes, "JumpScares" no).
local function hasOwnerName(text)
    local lower = Parser.clean(text):lower()
    for _, name in ipairs(Config.OwnerNames) do
        local wanted = name:lower()
        local s, e = lower:find(wanted, 1, true)
        while s do
            local before = s > 1 and lower:sub(s - 1, s - 1) or " "
            local after = lower:sub(e + 1, e + 1)
            if not before:match("[%w_]") and not after:match("[%w_]") then
                return true
            end
            s, e = lower:find(wanted, e + 1, true)
        end
    end
    return false
end

-- true / false: the label's centre is / is not in the top zone. nil: not laid out yet.
local function inTopZone(label)
    local size, pos = label.AbsoluteSize, label.AbsolutePosition
    if size.X < 1 and size.Y < 1 and pos.X == 0 and pos.Y == 0 then
        return nil
    end
    local camera = Workspace.CurrentCamera
    local height = camera and camera.ViewportSize.Y or 0
    if height <= 0 then
        return true
    end
    return pos.Y + size.Y / 2 <= height * Config.AnnouncementZone
end

-- The centre is inside the game window (windows that slide in start outside it).
local function insideViewport(gui)
    local camera = Workspace.CurrentCamera
    if not camera then
        return true
    end
    local vp = camera.ViewportSize
    local c = centerOf(gui)
    return c.X >= 0 and c.X <= vp.X and c.Y >= -guiInset().Y and c.Y <= vp.Y
end

local function signalOf(inst, name)
    local ok, signal = pcall(function()
        return inst[name]
    end)
    if ok and typeof(signal) == "RBXScriptSignal" then
        return signal
    end
    return nil
end

-- Runs the game's own handlers of one signal (getconnections). true if at least one ran.
local function fireConnections(signal)
    if not getconnections then
        return false
    end
    local ok, connections = pcall(getconnections, signal)
    if not ok or type(connections) ~= "table" or #connections == 0 then
        return false
    end
    local fired = 0
    for _, connection in ipairs(connections) do
        local okFire = pcall(function()
            if connection.Fire then
                connection:Fire()
            elseif type(connection.Function) == "function" then
                task.spawn(connection.Function)
            else
                error("no Fire / Function")
            end
        end)
        if okFire then
            fired += 1
        end
    end
    return fired > 0
end

---------------------------------------------------------------- finding things

local function sizeLimits(textObj)
    local s = textObj.AbsoluteSize
    return math.max(6 * s.X, 160), math.max(6 * s.Y, 120)
end

-- The button a free-standing label belongs to: the one under it, else the nearest one.
-- Only buttons in scope with the same visibility compete, so a hidden window lying at the
-- same place on screen (inventory, shop) can never be picked.
local function buttonNear(textObj, scope)
    scope = scope or textObj:FindFirstAncestorWhichIsA("LayerCollector")
    if not scope then
        return nil, nil
    end
    local visible = isOnScreen(textObj)
    local buttons, rects = {}, {}
    for _, d in ipairs(scope:GetDescendants()) do
        if d:IsA("GuiButton") and not isOwn(d) and isOnScreen(d) == visible then
            table.insert(buttons, d)
            table.insert(rects, rectOf(d))
        end
    end
    local c = centerOf(textObj)
    local maxW, maxH = sizeLimits(textObj)
    local index, how = GuiPick.nearest(c.X, c.Y, rects, math.max(70, 3 * textObj.AbsoluteSize.Y), maxW, maxH)
    if index then
        return buttons[index], how
    end
    return nil, nil
end

-- What to press for a text such as "Valider" or "Codes".
local function targetForText(textObj, allowLabel, scope)
    if textObj:IsA("GuiButton") then
        return textObj, "button text"
    end
    local up = textObj:FindFirstAncestorWhichIsA("GuiButton")
    if up then
        local maxW, maxH = sizeLimits(textObj)
        if up.AbsoluteSize.X <= maxW and up.AbsoluteSize.Y <= maxH then
            return up, "label in button"
        end
    end
    local near, how = buttonNear(textObj, scope)
    if near then
        return near, "label " .. how .. " button"
    end
    if allowLabel then
        return textObj, "label only"
    end
    return nil, nil
end

local function findTargets(root, texts, allowLabel)
    local out, seen = {}, {}
    for _, d in ipairs(root:GetDescendants()) do
        if (d:IsA("TextLabel") or d:IsA("TextButton")) and not isOwn(d) and GuiText.matchesExact(d.Text, texts) then
            local target, how = targetForText(d, allowLabel, root:IsA("GuiBase2d") and root or nil)
            if target and not seen[target] then
                seen[target] = true
                table.insert(out, { target = target, how = how })
            end
        end
    end
    return out
end

local function closestTo(list, point)
    local best, bestDistance = nil, math.huge
    for _, entry in ipairs(list) do
        local distance = (centerOf(entry.target) - point).Magnitude
        if distance < bestDistance then
            best, bestDistance = entry, distance
        end
    end
    return best
end

-- The smallest container around the box that also holds a "Valider": the CODES window.
local function windowAround(box)
    local node = box.Parent
    for _ = 1, 8 do
        if not node or node == playerGui then
            break
        end
        local found = findTargets(node, GuiCfg.SubmitTexts, true)
        if #found > 0 then
            return node, closestTo(found, centerOf(box))
        end
        if node:IsA("LayerCollector") then
            break
        end
        node = node.Parent
    end
    return nil, nil
end

local function mentionsCodes(window)
    for _, d in ipairs(window:GetDescendants()) do
        if d:IsA("TextLabel") and GuiText.contains(d.Text, GuiCfg.WindowHints) then
            return true
        end
    end
    return false
end

-- { box, window, submit, how } or nil.
local function locateWindow()
    local pinnedBox = resolveGuiPath(GuiCfg.TextBoxPath)
    local boxes = {}
    if pinnedBox and pinnedBox:IsA("TextBox") then
        boxes = { pinnedBox }
    else
        pinnedBox = nil
        for _, inst in ipairs(playerGui:GetDescendants()) do
            if inst:IsA("TextBox") and not isOwn(inst) then
                table.insert(boxes, inst)
            end
        end
    end
    local pinnedSubmit = resolveGuiPath(GuiCfg.SubmitPath)
    local best, bestScore = nil, 0
    for _, box in ipairs(boxes) do
        local hinted = GuiText.contains(box.PlaceholderText, GuiCfg.TextBoxHints)
            or GuiText.contains(box.Text, GuiCfg.TextBoxHints)
        local window, submit = windowAround(box)
        if pinnedSubmit and pinnedSubmit:IsA("GuiObject") then
            window = window or pinnedSubmit.Parent
            submit = { target = pinnedSubmit, how = "pinned SubmitPath" }
        end
        if window and submit then
            local mentions = mentionsCodes(window)
            if hinted or mentions or pinnedBox then
                local score = (pinnedBox and 10 or 0) + (hinted and 3 or 0) + (mentions and 1 or 0) + (isOnScreen(box) and 1 or 0)
                if score > bestScore then
                    best = { box = box, window = window, submit = submit.target, how = submit.how }
                    bestScore = score
                end
            end
        end
    end
    if best then
        lastCodesWindow = best.window
    end
    return best
end

-- HUD buttons that open the CODES window, best first. Only visible ones outside the window.
local function openerCandidates(window)
    local exclude = (window and not window:IsA("LayerCollector")) and window or nil
    local entries, byButton = {}, {}
    local function add(button, points, why)
        if not button or not button:IsA("GuiButton") or isOwn(button) then
            return
        end
        if (exclude and button:IsDescendantOf(exclude)) or not isOnScreen(button) then
            return
        end
        local entry = byButton[button]
        if not entry then
            entry = { button = button, score = 0, why = {}, order = #entries + 1 }
            byButton[button] = entry
            table.insert(entries, entry)
        end
        entry.score += points
        table.insert(entry.why, why)
    end
    local pinned = resolveGuiPath(GuiCfg.OpenPath)
    if pinned then
        add(pinned, 100, "pinned OpenPath")
    end
    for _, d in ipairs(playerGui:GetDescendants()) do
        if (d:IsA("TextLabel") or d:IsA("TextButton")) and not isOwn(d) and GuiText.matchesExact(d.Text, GuiCfg.OpenTexts) then
            local target, how = targetForText(d, false, nil)
            if target then
                add(target, how == "label near button" and 2 or 3, "text '" .. Parser.clean(d.Text) .. "' " .. how)
            end
        end
        if d:IsA("GuiButton") and GuiText.contains(d.Name, GuiCfg.OpenNames) then
            add(d, 2, "name " .. d.Name)
        end
    end
    table.sort(entries, function(a, b)
        if a.score ~= b.score then
            return a.score > b.score
        end
        return a.order < b.order
    end)
    return entries
end

---------------------------------------------------------------- pressing things

local MouseBackends = {}
if okVim and VirtualInputManager then
    table.insert(MouseBackends, {
        name = "VirtualInputManager",
        move = function(x, y)
            VirtualInputManager:SendMouseMoveEvent(x, y, game)
        end,
        down = function(x, y)
            VirtualInputManager:SendMouseButtonEvent(x, y, 0, true, game, 1)
        end,
        up = function(x, y)
            VirtualInputManager:SendMouseButtonEvent(x, y, 0, false, game, 1)
        end,
    })
end
if okVirtualUser and VirtualUser then
    table.insert(MouseBackends, {
        name = "VirtualUser",
        move = function(x, y)
            VirtualUser:MoveMouse(Vector2.new(x, y), Workspace.CurrentCamera.CFrame)
        end,
        down = function(x, y)
            VirtualUser:Button1Down(Vector2.new(x, y), Workspace.CurrentCamera.CFrame)
        end,
        up = function(x, y)
            VirtualUser:Button1Up(Vector2.new(x, y), Workspace.CurrentCamera.CFrame)
        end,
    })
end
if type(mousemoveabs) == "function" and type(mouse1press) == "function" and type(mouse1release) == "function" then
    table.insert(MouseBackends, {
        name = "executor mouse",
        move = function(x, y)
            mousemoveabs(x, y)
        end,
        down = function()
            mouse1press()
        end,
        up = function()
            mouse1release()
        end,
    })
end

-- Listens on the target itself: hover (MouseEnter / MouseMoved) and every click signal.
local function connectListeners(target, onHover, onClick)
    local connections = {}
    local function listen(name, callback)
        local signal = signalOf(target, name)
        if signal then
            local ok, connection = pcall(function()
                return signal:Connect(callback)
            end)
            if ok and connection then
                table.insert(connections, connection)
            end
        end
    end
    if onHover then
        listen("MouseEnter", onHover)
        listen("MouseMoved", onHover)
    end
    if onClick then
        for _, name in ipairs({ "Activated", "MouseButton1Click", "MouseButton1Down", "MouseButton1Up" }) do
            listen(name, onClick)
        end
        listen("InputBegan", function(input)
            if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
                onClick()
            end
        end)
    end
    return function()
        for _, connection in ipairs(connections) do
            pcall(function()
                connection:Disconnect()
            end)
        end
    end
end

local function isHovered(target, hovered)
    if hovered.value then
        return true
    end
    local ok, state = pcall(function()
        local s = target.GuiState
        return s == Enum.GuiState.Hover or s == Enum.GuiState.Press
    end)
    return ok and state == true
end

-- Our own panel must not catch the clicks meant for the game.
local function withOwnGuiHidden(callback)
    local hidden = ownGui ~= nil and ownGui.Enabled
    if hidden then
        ownGui.Enabled = false
    end
    local ok, a, b, c = pcall(callback)
    if hidden and not unloaded then
        ownGui.Enabled = true
    end
    if not ok then
        return false, "error: " .. tostring(a)
    end
    return a, b, c
end

local function offsetCandidates()
    local list = {}
    local function add(v)
        for _, e in ipairs(list) do
            if (e - v).Magnitude < 0.5 then
                return
            end
        end
        table.insert(list, v)
    end
    if mouseCache then
        add(mouseCache.offset)
    end
    add(guiInset()) -- screen position = AbsolutePosition + top bar inset
    add(Vector2.zero)
    return list
end

local function backendCandidates()
    local list = {}
    if mouseCache then
        table.insert(list, mouseCache.backend)
    end
    for _, backend in ipairs(MouseBackends) do
        if not mouseCache or backend ~= mouseCache.backend then
            table.insert(list, backend)
        end
    end
    return list
end

-- Moves the pointer onto the target; true once the game itself reports it there.
local function hoverWith(target, backend, offset, hovered)
    pcall(backend.move, 2, 2) -- step away so MouseEnter fires on arrival
    task.wait()
    task.wait()
    if isHovered(target, { value = false }) then
        return false -- the pointer did not leave: this backend does not drive it
    end
    hovered.value = false
    local c = centerOf(target) + offset
    if not pcall(backend.move, c.X, c.Y) then
        return false
    end
    local deadline = os.clock() + 0.25
    repeat
        task.wait()
    until isHovered(target, hovered) or os.clock() > deadline
    return isHovered(target, hovered)
end

-- nil = pointer never got onto the target, true = clicked and the button saw it,
-- false = clicked but the button saw nothing.
local function tryMouse(target, backend, offset, hovered, clicked)
    if not hoverWith(target, backend, offset, hovered) then
        return nil
    end
    local c = centerOf(target) + offset
    clicked.value = false
    pcall(backend.down, c.X, c.Y)
    task.wait(0.04)
    pcall(backend.up, c.X, c.Y)
    local waitUntil = os.clock() + 0.35
    while not clicked.value and os.clock() < waitUntil do
        task.wait()
    end
    return clicked.value
end

-- Clicks only once the engine itself reports the pointer over the target, so a wrong offset
-- can never click a neighbour (that is what opened the inventory in 2.1.0).
local function verifiedClick(target)
    if #MouseBackends == 0 then
        return false, "no virtual mouse in this executor"
    end
    if mouseMisses >= 2 and not mouseCache then
        return false, "virtual mouse does not reach buttons here"
    end
    local hovered, clicked = { value = false }, { value = false }
    local stop = connectListeners(target, function()
        hovered.value = true
    end, function()
        clicked.value = true
    end)
    local ok, how, confirmed = withOwnGuiHidden(function()
        for _, backend in ipairs(backendCandidates()) do
            for _, offset in ipairs(offsetCandidates()) do
                local result = tryMouse(target, backend, offset, hovered, clicked)
                if result ~= nil then
                    mouseCache = { backend = backend, offset = offset }
                    return true, string.format("mouse %s +%d", backend.name, math.floor(offset.Y)), result
                end
            end
        end
        return false, "virtual mouse never reached it"
    end)
    stop()
    if ok then
        mouseMisses = 0
    else
        mouseMisses += 1
        if mouseMisses == 2 and not mouseCache then
            log("the virtual mouse does not reach buttons here: keyboard selection is used from now on")
        end
    end
    return ok, how, confirmed
end

-- Parks the virtual mouse on the target, checked by the game, without clicking.
local function aimAt(target)
    if #MouseBackends == 0 or not isOnScreen(target) or (mouseMisses >= 2 and not mouseCache) then
        return nil
    end
    local hovered = { value = false }
    local stop = connectListeners(target, function()
        hovered.value = true
    end, nil)
    local aim = withOwnGuiHidden(function()
        for _, backend in ipairs(backendCandidates()) do
            for _, offset in ipairs(offsetCandidates()) do
                if hoverWith(target, backend, offset, hovered) then
                    mouseCache = { backend = backend, offset = offset }
                    return {
                        target = target,
                        backend = backend,
                        offset = offset,
                        pos = target.AbsolutePosition,
                        size = target.AbsoluteSize,
                    }
                end
            end
        end
        return nil
    end)
    stop()
    return type(aim) == "table" and aim or nil
end

local function sendEnter()
    if okVim and VirtualInputManager then
        VirtualInputManager:SendKeyEvent(true, Enum.KeyCode.Return, false, game)
        task.wait(0.04)
        VirtualInputManager:SendKeyEvent(false, Enum.KeyCode.Return, false, game)
        return true
    elseif type(keypress) == "function" and type(keyrelease) == "function" then
        keypress(0x0D)
        task.wait(0.04)
        keyrelease(0x0D)
        return true
    end
    return false
end

-- UI navigation: select the button and press Enter. No screen coordinates involved.
local function selectAndEnter(button)
    if not button:IsA("GuiButton") then
        return false
    end
    local fired = { value = false }
    local stop = connectListeners(button, nil, function()
        fired.value = true
    end)
    local previous = GuiService.SelectedObject
    local wasSelectable = button.Selectable
    pcall(function()
        button.Selectable = true
        GuiService.SelectedObject = button
    end)
    task.wait()
    if GuiService.SelectedObject == button then
        local okSend, sent = pcall(sendEnter)
        if okSend and sent then
            local deadline = os.clock() + 0.35
            while not fired.value and os.clock() < deadline do
                task.wait()
            end
        end
    end
    pcall(function()
        GuiService.SelectedObject = previous
    end)
    pcall(function()
        button.Selectable = wasSelectable
    end)
    stop()
    return fired.value
end

local function fireHandlers(button)
    if not button:IsA("GuiButton") then
        return false, nil
    end
    local used = {}
    for _, name in ipairs({ "MouseButton1Down", "MouseButton1Up", "MouseButton1Click", "Activated" }) do
        local signal = signalOf(button, name)
        if signal and fireConnections(signal) then
            table.insert(used, name)
        end
    end
    if #used > 0 then
        return true, "game handlers " .. table.concat(used, "+")
    end
    if not getconnections and type(firesignal) == "function" then
        local okA = pcall(firesignal, button.Activated)
        local okC = pcall(firesignal, button.MouseButton1Click)
        if okA or okC then
            return true, "firesignal (unconfirmed)"
        end
    end
    return false, nil
end

-- Unchecked click at the usual position. Only used inside the CODES window, never on the HUD.
local function blindClick(target)
    local backend = (mouseCache and mouseCache.backend) or MouseBackends[1]
    if not backend then
        return false
    end
    local offset = (mouseCache and mouseCache.offset) or guiInset()
    local c = centerOf(target) + offset
    local ok = withOwnGuiHidden(function()
        local moved = pcall(backend.move, c.X, c.Y)
        task.wait()
        local pressed = pcall(backend.down, c.X, c.Y)
        task.wait(0.04)
        pcall(backend.up, c.X, c.Y)
        return moved and pressed
    end)
    return ok == true
end

-- Verified mouse click, then UI navigation, then the game's handlers, then (if allowed) a
-- blind click. Refuses anything that is not on screen.
local function pressTarget(target, allowBlind, skipMouse)
    if not isOnScreen(target) or not insideViewport(target) then
        return false, "not on screen"
    end
    local isButton = target:IsA("GuiButton")
    local why = "no virtual mouse reached it"
    if not skipMouse then
        local okClick, how, confirmed = verifiedClick(target)
        if okClick and confirmed then
            return true, how
        end
        if okClick and not isButton then
            return true, how .. " (unconfirmed)"
        end
        why = okClick and (how .. " but the button saw no click") or how
    end
    if isButton then
        if selectAndEnter(target) then
            return true, "selection + Enter"
        end
        local okHandlers, howHandlers = fireHandlers(target)
        if okHandlers then
            return true, howHandlers
        end
    end
    if allowBlind and blindClick(target) then
        return true, "mouse click (unverified)"
    end
    return false, why
end

-- Down and up in the same frame; if the game ever misses that, a frame is left between them.
local sameFrameClick = true

-- The mouse already rests on Valider (parked while the words came in): one click, now.
local function fastPress(aim)
    local target = aim.target
    if not target.Parent or not isOnScreen(target)
        or (target.AbsolutePosition - aim.pos).Magnitude > 1 or (target.AbsoluteSize - aim.size).Magnitude > 1 then
        return false, "Valider moved"
    end
    local clicked = { value = false }
    local stop = connectListeners(target, nil, function()
        clicked.value = true
    end)
    local c = centerOf(target) + aim.offset
    local leaveGap = not sameFrameClick
    withOwnGuiHidden(function()
        pcall(aim.backend.move, c.X, c.Y)
        pcall(aim.backend.down, c.X, c.Y)
        if leaveGap then
            task.wait()
        end
        pcall(aim.backend.up, c.X, c.Y)
        task.wait()
    end)
    local deadline = os.clock() + 0.25
    while not clicked.value and os.clock() < deadline do
        task.wait()
    end
    stop()
    if clicked.value then
        return true, "instant click (" .. aim.backend.name .. ")"
    end
    if not target:IsA("GuiButton") then
        return true, "instant click (" .. aim.backend.name .. ", unconfirmed)"
    end
    sameFrameClick = false
    return false, "instant click not seen"
end

---------------------------------------------------------------- opening, submitting

local function forceShow(inst)
    local changed = {}
    local node = inst
    while node and node ~= playerGui do
        if node:IsA("GuiObject") and not node.Visible then
            table.insert(changed, { node, "Visible" })
            node.Visible = true
        elseif node:IsA("LayerCollector") and not node.Enabled then
            table.insert(changed, { node, "Enabled" })
            node.Enabled = true
        end
        node = node.Parent
    end
    return function()
        for _, change in ipairs(changed) do
            pcall(function()
                change[1][change[2]] = false
            end)
        end
    end
end

-- Waits until the code box is on screen and has stopped moving (open animation done),
-- then locates everything again so only visible buttons compete.
local function waitForWindow(timeout)
    local deadline = os.clock() + timeout
    local watched, lastPos, lastSize, stable = nil, nil, nil, 0
    while os.clock() < deadline and not unloaded do
        if not watched or not watched.box.Parent then
            watched = locateWindow()
            lastPos, lastSize, stable = nil, nil, 0
        end
        if watched and isOnScreen(watched.box) and insideViewport(watched.box) then
            local pos, size = watched.box.AbsolutePosition, watched.box.AbsoluteSize
            if lastPos and (pos - lastPos).Magnitude < 0.5 and (size - lastSize).Magnitude < 0.5 then
                stable += 1
                if stable >= 2 then
                    local fresh = locateWindow()
                    if fresh and isOnScreen(fresh.submit) and insideViewport(fresh.submit) then
                        return fresh
                    end
                end
            else
                stable = 0
            end
            lastPos, lastSize = pos, size
        end
        task.wait(watched and 0.05 or 0.1)
    end
    return nil
end

local function openCodesWindow(found)
    local top = openerCandidates(found and found.window)[1]
    if top then
        local pressed, how = pressTarget(top.button, false)
        log(string.format("open: %s %s via %s [%s]", pressed and "pressed" or "could not press",
            pathFromPlayerGui(top.button), tostring(how), table.concat(top.why, ", ")))
        if pressed then
            local shown = waitForWindow(GuiCfg.OpenTimeout)
            if shown then
                return shown, { kind = "button" }
            end
            log("open: no CODES window after that press")
        end
    end
    found = found or locateWindow()
    if found then
        local restoreSubmit = forceShow(found.submit)
        local restoreBox = forceShow(found.box)
        local function restore()
            restoreBox()
            restoreSubmit()
        end
        local shown = waitForWindow(0.8)
        if shown then
            log("open: CODES window made visible directly")
            return shown, { kind = "forced", restore = restore }
        end
        restore()
        return nil, "CODES window exists but stays off screen"
    end
    if top then
        return nil, "the 'Codes' button opened no CODES window - SCAN, COPY LOG, send it"
    end
    return nil, "no CODES window and no 'Codes' button found - SCAN, COPY LOG, send it"
end

-- Collects what the game answers: the box text, changed texts in the window, new labels.
local function startFeedbackWatch(found)
    local before = {}
    for _, d in ipairs(found.window:GetDescendants()) do
        if d:IsA("TextLabel") or d:IsA("TextButton") then
            before[d] = d.Text
        end
    end
    local added = {}
    local connection = playerGui.DescendantAdded:Connect(function(inst)
        if inst:IsA("TextLabel") and not isOwn(inst) and #added < 20 then
            table.insert(added, inst)
        end
    end)
    return function(code)
        connection:Disconnect()
        local notes, seen = {}, {}
        local function note(text)
            local t = Parser.clean(text)
            if t ~= "" and t:upper() ~= code:upper() and not seen[t] and #notes < 3 then
                seen[t] = true
                table.insert(notes, #t > 60 and (t:sub(1, 57) .. "...") or t)
            end
        end
        if found.box.Parent then
            note(found.box.Text)
        end
        for inst, old in pairs(before) do
            if inst.Parent and inst.Text ~= old then
                note(inst.Text)
            end
        end
        for _, inst in ipairs(added) do
            if inst.Parent then
                note(inst.Text)
            end
        end
        return notes
    end
end

local function closeIfOpened(found, opened)
    if not opened or not GuiCfg.CloseAfterSubmit then
        return
    end
    if opened.kind == "forced" then
        opened.restore()
        return
    end
    local close = findTargets(found.window, GuiCfg.CloseTexts, false)[1]
    if close then
        pressTarget(close.target, false)
    end
end

---------------------------------------------------------------- ready before the last word

-- Opened as soon as "USE CODE :" appears: the words are typed in as they come and the mouse
-- already rests on Valider, so the last word only costs one click.
local Prep = {
    state = "idle", -- idle | opening | ready | failed
    session = nil, -- detector session it was prepared for
    found = nil, -- { box, window, submit }
    opened = nil, -- how the script opened the window (to close it again)
    aim = nil, -- mouse parked on Valider
    mouseFailed = false,
    want = "", -- what the code box should show
    busy = false, -- a submit is pressing Valider right now
    generation = 0,
}

local function windowShown(found)
    return found ~= nil and found.box.Parent ~= nil and found.submit.Parent ~= nil
        and isOnScreen(found.box) and insideViewport(found.box) and isOnScreen(found.submit)
end

local function showWant()
    local found = Prep.found
    if not Prep.busy and found and found.box.Parent and found.box.Text ~= Prep.want then
        found.box.Text = Prep.want
    end
end

local function typeWords(text)
    Prep.want = text
    showWant()
end

local function releaseWindow()
    if Prep.busy then
        return
    end
    Prep.generation += 1
    local found, opened = Prep.found, Prep.opened
    Prep.state, Prep.session, Prep.found, Prep.opened, Prep.aim, Prep.want = "idle", nil, nil, nil, nil, ""
    if found and found.box.Parent then
        pcall(function()
            found.box.Text = ""
        end)
    end
    if found and opened then
        task.spawn(function()
            pcall(closeIfOpened, found, opened)
        end)
    end
end

local function prepareWindow(sessionId)
    Prep.session = sessionId
    Prep.want = ""
    if Prep.state == "opening" then
        return
    end
    if Prep.state == "ready" and windowShown(Prep.found) then
        showWant()
        return
    end
    local generation = Prep.generation
    Prep.state, Prep.found, Prep.aim, Prep.mouseFailed = "opening", nil, nil, false
    task.spawn(function()
        local ok, err = pcall(function()
            local found = locateWindow()
            local opened = nil
            if not windowShown(found) then
                local shown, info = openCodesWindow(found)
                if not shown then
                    if Prep.generation == generation then
                        Prep.state = "failed"
                    end
                    log("get ready: " .. tostring(info))
                    return
                end
                found, opened = shown, info
            end
            if Prep.generation ~= generation then
                if opened then
                    closeIfOpened(found, opened) -- the announcement ended while opening
                end
                return
            end
            Prep.found, Prep.opened = found, opened
            showWant()
            local aim = aimAt(found.submit)
            if Prep.generation ~= generation then
                return
            end
            Prep.aim, Prep.mouseFailed = aim, aim == nil
            Prep.state = "ready"
            log("ready: CODES window open, " .. (aim and ("mouse on Valider (" .. aim.backend.name .. ")") or "no virtual mouse on Valider"))
            Ui.refresh()
        end)
        if not ok then
            if Prep.generation == generation then
                Prep.state = "failed"
            end
            reportError("get ready", err)
        end
    end)
end

local function submitViaGui(code)
    -- normally the window was opened when "USE CODE :" appeared, long before the last word
    local readyBy = os.clock() + GuiCfg.OpenTimeout + 2
    while Prep.state == "opening" and os.clock() < readyBy do
        task.wait()
    end
    local fromPrep = Prep.state == "ready" and windowShown(Prep.found)
    local found, opened, aim = nil, nil, nil
    if fromPrep then
        found, aim = Prep.found, Prep.aim
    else
        found = locateWindow()
        if not windowShown(found) then
            local shown, info = openCodesWindow(found)
            if not shown then
                return false, info
            end
            found, opened = shown, info
        end
    end

    Prep.busy = true
    Prep.want = code
    found.box.Text = code
    local finishWatch = startFeedbackWatch(found)
    replyGuardUntil = os.clock() + GuiCfg.FeedbackWait + 4

    local okPress, pressed, how = pcall(function()
        local done, method = false, nil
        if aim and aim.target == found.submit then
            done, method = fastPress(aim)
        end
        if not done then
            done, method = pressTarget(found.submit, true, fromPrep and Prep.mouseFailed)
        end
        if not done then
            -- last resort: Enter inside the box, for games that redeem on FocusLost
            local okEnter = pcall(function()
                found.box:CaptureFocus()
                found.box.Text = code
                found.box:ReleaseFocus(true)
            end)
            if okEnter then
                done, method = true, "Enter in the code box (unconfirmed)"
            end
        end
        return done, method
    end)
    Prep.busy = false
    if not okPress then
        pressed, how = false, "error: " .. tostring(pressed)
    end
    if not pressed then
        finishWatch(code)
        lastPress = "failed: " .. tostring(how)
        return false, "code typed in, Valider not pressed (" .. tostring(how) .. ") - press it yourself"
    end
    lastPress = how

    -- the game's answer and closing happen in the background, the next code is not held up
    local session = Prep.session
    task.spawn(function()
        task.wait(GuiCfg.FeedbackWait)
        local notes = finishWatch(code)
        if #notes > 0 then
            Display.result = "game: " .. table.concat(notes, " / ")
            log("game answer to " .. code .. ": " .. table.concat(notes, " / "))
            Ui.refresh()
        end
        if fromPrep then
            if Prep.session == session and not (detector and detector:hasOpen()) then
                releaseWindow()
            end
        else
            pcall(closeIfOpened, found, opened)
        end
    end)
    return true, "Valider pressed via " .. how
end

local function yesNo(value)
    return value and "yes" or "no"
end

local function scanCodesGui()
    log("---- SCAN " .. Config.Version .. " ----")
    log(string.format("executor: getconnections=%s firesignal=%s VIM=%s VirtualUser=%s mousemoveabs=%s",
        yesNo(getconnections), yesNo(firesignal), yesNo(okVim and VirtualInputManager),
        yesNo(okVirtualUser and VirtualUser), yesNo(mousemoveabs)))
    local inset = guiInset()
    log(string.format("gui inset %d,%d | mouse that worked: %s", math.floor(inset.X), math.floor(inset.Y),
        mouseCache and string.format("%s +%d", mouseCache.backend.name, math.floor(mouseCache.offset.Y)) or "none yet"))
    log("last press: " .. lastPress)
    local found = locateWindow()
    if found then
        log("CODES window " .. (isOnScreen(found.box) and "[open] " or "[closed] ") .. pathFromPlayerGui(found.window))
        log("TextBoxPath = " .. pathFromPlayerGui(found.box))
        log("SubmitPath = " .. pathFromPlayerGui(found.submit) .. " (" .. found.submit.ClassName .. ", " .. found.how .. ")")
        if getconnections and found.submit:IsA("GuiButton") then
            local counts = {}
            for _, name in ipairs({ "Activated", "MouseButton1Click", "MouseButton1Down", "MouseButton1Up" }) do
                local okCount, list = pcall(getconnections, signalOf(found.submit, name))
                table.insert(counts, name .. "=" .. ((okCount and type(list) == "table") and tostring(#list) or "?"))
            end
            log("Valider handlers: " .. table.concat(counts, " "))
        end
    else
        log("CODES window: not found (normal if the game builds it only when opened)")
    end
    local banners = 0
    for _, d in ipairs(playerGui:GetDescendants()) do
        if banners < 3 and (d:IsA("TextLabel") or d:IsA("TextButton")) and not isOwn(d) and hasOwnerName(d.Text) and inTopZone(d)
            and not (lastCodesWindow and d:IsDescendantOf(lastCodesWindow)) then
            banners += 1
            log("owner text at the top: '" .. Parser.clean(d.Text) .. "' " .. pathFromPlayerGui(d))
        end
    end
    if banners == 0 then
        log("owner text at the top: none right now (" .. table.concat(Config.OwnerNames, ", ") .. ")")
    end
    local candidates = openerCandidates(found and found.window)
    if #candidates == 0 then
        log("'Codes' button: not found")
    end
    for i = 1, math.min(3, #candidates) do
        local c = candidates[i]
        log(string.format("%s OpenPath = %s (%s, score %d: %s)", i == 1 and "->" or "  ",
            pathFromPlayerGui(c.button), c.button.ClassName, c.score, table.concat(c.why, ", ")))
    end
end

--------------------------------------------------------------------------------
-- Submitting
--------------------------------------------------------------------------------

local lastSubmitAt = 0

local function submitViaRemote(sendCode)
    local redeem = Config.GameProfile.Redeem
    if type(redeem.Path) ~= "table" then
        return false, "REDEEM REMOTE UNSET - code not sent, copy it by hand"
    end
    local remote = resolvePath(redeem.Path)
    if not remote then
        return false, "redeem remote not found: " .. table.concat(redeem.Path, ".")
    end
    local args = { sendCode }
    if type(redeem.BuildArgs) == "function" then
        local okArgs, built = pcall(redeem.BuildArgs, sendCode)
        if not okArgs or type(built) ~= "table" then
            return false, "BuildArgs failed: " .. tostring(built)
        end
        args = built
    end
    if remote:IsA("RemoteFunction") then
        local ok, result = pcall(function()
            return remote:InvokeServer(table.unpack(args))
        end)
        if not ok then
            return false, "InvokeServer error: " .. tostring(result)
        end
        return true, "server replied: " .. describe(result)
    elseif remote:IsA("RemoteEvent") then
        local ok, err = pcall(function()
            remote:FireServer(table.unpack(args))
        end)
        if not ok then
            return false, "FireServer error: " .. tostring(err)
        end
        return true, "SENT (a RemoteEvent gives no reply)"
    end
    return false, "redeem path is not a RemoteEvent or RemoteFunction"
end

local function submitCode(code)
    local redeem = Config.GameProfile.Redeem
    local sendCode = code
    if redeem.CaseMode == "upper" then
        sendCode = code:upper()
    elseif redeem.CaseMode == "lower" then
        sendCode = code:lower()
    end
    lastSubmitAt = os.clock()
    if redeem.Mode == "remote" then
        return submitViaRemote(sendCode)
    end
    return submitViaGui(sendCode)
end

local submitted = {} -- upper-cased codes that were sent successfully
local queue = {}
local working = false
local runQueue

local function enqueueSubmit(code, origin)
    local key = code:upper()
    if origin == "auto" and submitted[key] then
        setStatus("ALREADY SUBMITTED", Theme.Warn)
        log("skip, already submitted: " .. code)
        return
    end
    table.insert(queue, { code = code, origin = origin })
    if not working then
        working = true
        task.spawn(runQueue)
    end
end

runQueue = function()
    while #queue > 0 do
        local job = table.remove(queue, 1)
        setStatus("SUBMITTING " .. string.upper(job.code), Theme.Warn)
        local okCall, ok, message = pcall(submitCode, job.code)
        if not okCall then
            ok, message = false, tostring(ok)
        end
        if ok then
            submitted[job.code:upper()] = true
        end
        Display.result = message
        setStatus(ok and "SUBMITTED" or "SUBMIT FAILED", ok and Theme.Good or Theme.Bad)
        log((ok and "submitted " or "submit failed ") .. job.code .. " (" .. job.origin .. "): " .. message)
        Ui.flash(ok and Theme.Good or Theme.Bad)
        Ui.refresh()
    end
    working = false
end

--------------------------------------------------------------------------------
-- Detection wiring
--------------------------------------------------------------------------------

local labelBirth = setmetatable({}, { __mode = "k" }) -- label -> os.clock() it appeared (0 = at start)
local holderOf = setmetatable({}, { __mode = "k" }) -- trigger label -> frame holding its messages
local ignoredLogged = {}

-- The frame that holds an announcement: the parent, or the grandparent when both are frames.
local function messageHolder(label)
    local parent = label.Parent
    if parent and parent:IsA("GuiObject") then
        local grand = parent.Parent
        if grand and grand:IsA("GuiObject") then
            return grand
        end
    end
    return parent
end

-- Without a sender name in front of the words, only the trigger label itself or a label made
-- for this announcement next to it may carry the next words.
local function isRelatedLabel(origin, key, armedAt)
    if key == origin then
        return true
    end

    if typeof(origin) ~= "Instance" or typeof(key) ~= "Instance" then
        return false
    end

    local born = labelBirth[key]
    if not born or born < armedAt - 0.05 then
        return false
    end

    local holder = holderOf[origin]
    if holder ~= nil and holder.Parent ~= nil and key:IsDescendantOf(holder) then
        return true
    end

    -- Nouveau banner cloné par message
    return isOwnerTrigger(key, "")
end

-- A trigger counts only in the owner's announcement: his name before it in the same text, or
-- in a label next to it (the purple "JumpScare:" may be a label of its own).
local function isOwnerTrigger(key, prefix)
    if #Config.OwnerNames == 0 or hasOwnerName(prefix) then
        return true
    end
    if typeof(key) ~= "Instance" then
        return false
    end
    local holder = messageHolder(key)
    if not holder or holder == playerGui then
        return false
    end
    for _, d in ipairs(holder:GetDescendants()) do
        if d ~= key and (d:IsA("TextLabel") or d:IsA("TextButton")) and hasOwnerName(d.Text) then
            return true
        end
    end
    return false
end

local function formatCode(words)
    local code = table.concat(words, Config.CodeFormat.Joiner)
    if Config.CodeFormat.Upper then
        code = code:upper()
    end
    return code
end

local function sourceName(key)
    if typeof(key) == "Instance" then
        return pathFromPlayerGui(key)
    end
    return tostring(key)
end

local function newCodeDetector()
    return Detector.new({
        extraTriggers = Config.ExtraTriggers,
        getWordCount = function()
            return Prefs.SubmitAfterWords
        end,
        dedupeSeconds = Config.DedupeSeconds,
        settleMin = Config.SettleMin,
        settleMax = Config.SettleSeconds,
        settleFactor = Config.SettleFactor,
        typingDeltaMax = Config.TypingDeltaMax,
        continueSeconds = Config.ContinueSeconds,
        noiseWords = Config.NoiseWords,
        isRelated = isRelatedLabel,
        allowTrigger = isOwnerTrigger,
        oneWordPerMessage = Config.OneWordPerMessage,
    })
end
detector = newCodeDetector()

local function sendsCode(ev)
    return not ev.duplicate and Prefs.AutoSubmit
        and not (os.clock() < replyGuardUntil and GuiText.looksLikeReply(ev.code, Config.ReplyWords))
end

local function handleEvents(events)
    -- speed first: the window gets ready and Valider is pressed before anything is redrawn
    for _, ev in ipairs(events) do
        if ev.kind == "armed" then
            if typeof(ev.source) == "Instance" then
                holderOf[ev.source] = messageHolder(ev.source)
            end
            if Prefs.AutoSubmit and Config.GameProfile.Redeem.Mode ~= "remote" then
                prepareWindow(ev.session)
            end
        elseif ev.kind == "complete" and sendsCode(ev) then
            ev.sent = true
            enqueueSubmit(formatCode(ev.words), "auto")
        end
    end
    for _, ev in ipairs(events) do
        if ev.kind == "armed" then
            Display.sessionId = ev.session
            Display.words = {}
            Display.need = ev.need
            Display.code = ""
            Display.result = ""
            Display.headline = "CODE DETECTED"
            setStatus("TRIGGER '" .. string.upper(ev.trigger) .. "' - WAITING FOR WORDS", Theme.Warn)
            ignoredLogged[ev.session] = 0
            log(string.format("trigger '%s'%s in %s (session %d)", ev.trigger,
                ev.sender ~= "" and (" after '" .. ev.sender .. "'") or "", sourceName(ev.source), ev.session))
            Ui.setCodeBox("")
        elseif ev.kind == "word" or ev.kind == "rewind" then
            local partial = formatCode(ev.words)
            Display.sessionId = ev.session
            Display.words = ev.words
            Display.need = ev.need
            Display.lastAdded = ev.index
            Display.headline = "CODE DETECTED"
            Display.result = "code so far: " .. partial
            setStatus(string.format("READING WORDS %d/%d", #ev.words, ev.need), Theme.Warn)
            Ui.setCodeBox(partial)
            if Prefs.AutoSubmit then
                typeWords(partial)
            end
            if ev.kind == "word" then
                log("word " .. ev.index .. ": " .. tostring(ev.word))
            else
                log("words corrected: " .. (partial ~= "" and partial or "(none yet)"))
            end
        elseif ev.kind == "complete" then
            local code = formatCode(ev.words)
            Display.sessionId = ev.session
            Display.words = ev.words
            Display.need = math.max(Display.need, #ev.words)
            Display.code = code
            Display.headline = "CODE DETECTED"
            if ev.duplicate then
                setStatus("DUPLICATE CODE IGNORED", Theme.Warn)
                log("duplicate ignored: " .. code)
            elseif ev.sent then
                setStatus(ev.revised and "CODE CORRECTED" or "CODE COMPLETE", Theme.Good)
                log((ev.revised and "corrected: " or "complete: ") .. code)
            elseif Prefs.AutoSubmit then
                setStatus("IGNORED - LOOKS LIKE THE GAME'S ANSWER", Theme.Warn)
                log("not sent, looks like the game's answer to our submit: " .. code)
            else
                setStatus("CODE COMPLETE - AUTO SUBMIT OFF", Theme.Good)
                log("complete (auto submit off): " .. code)
            end
            Display.result = "code: " .. code
            Ui.setCodeBox(code)
            Ui.flash(Theme.Good)
        elseif ev.kind == "ignored" then
            local count = (ignoredLogged[ev.session] or 0) + 1
            ignoredLogged[ev.session] = count
            if count <= 12 then
                log("not a code word: '" .. tostring(ev.text) .. "' (" .. tostring(ev.reason) .. ")")
            end
        elseif ev.kind == "abort" then
            if ev.reason ~= "another announcement completed" then
                log("announcement dropped (" .. ev.reason .. ")")
                if Display.sessionId == ev.session then
                    Display.headline = "ANNOUNCEMENT CHANGED"
                    setStatus("INCOMPLETE - " .. string.upper(ev.reason), Theme.Bad)
                end
                if Prep.session == ev.session and not detector:hasOpen() and not working then
                    releaseWindow()
                end
            end
        end
    end
    Ui.refresh()
end

---------------------------------------------------------------- riddles

local RiddleState = {
    status = "waiting for \"THE RIDDLE IS\"",
    expression = "",
    answer = "",
    history = {},
    session = nil,
}

local function newRiddleDetector()
    return RiddleDetector.new({
        extraTriggers = Config.Riddle.ExtraTriggers,
        allowTrigger = isOwnerTrigger,
        isRelated = isRelatedLabel,
        settleMin = Config.SettleMin,
        settleMax = Config.SettleSeconds,
        settleFactor = Config.SettleFactor,
        typingDeltaMax = Config.TypingDeltaMax,
        waitSeconds = Config.Riddle.WaitSeconds,
        decimals = Config.Riddle.Decimals,
    })
end
local riddleDetector = newRiddleDetector()
local riddleIgnored = 0

local function rememberRiddle(expression, answer)
    table.insert(RiddleState.history, 1, expression .. " = " .. answer)
    while #RiddleState.history > 5 do
        table.remove(RiddleState.history)
    end
end

local function handleRiddleEvents(events)
    -- speed first, like codes
    for _, ev in ipairs(events) do
        if ev.kind == "armed" then
            if typeof(ev.source) == "Instance" then
                holderOf[ev.source] = messageHolder(ev.source)
            end
            if Prefs.RiddleAuto and Config.GameProfile.Redeem.Mode ~= "remote" then
                prepareWindow("riddle:" .. ev.session)
            end
        elseif ev.kind == "solved" and Prefs.RiddleAuto then
            ev.sent = true
            enqueueSubmit(ev.answer, "riddle")
        end
    end
    for _, ev in ipairs(events) do
        if ev.kind == "armed" then
            riddleIgnored = 0
            RiddleState.session = ev.session
            RiddleState.expression, RiddleState.answer = "", ""
            RiddleState.status = "riddle spotted, waiting for the calculation"
            log("riddle trigger in " .. sourceName(ev.source))
        elseif ev.kind == "solved" then
            RiddleState.expression, RiddleState.answer = ev.expression, ev.answer
            RiddleState.status = (ev.revised and "corrected" or "solved") .. (ev.sent and ", sent" or ", auto solve is off")
            rememberRiddle(ev.expression, ev.answer)
            Display.result = "riddle: " .. ev.expression .. " = " .. ev.answer
            log(string.format("riddle %s: %s = %s", ev.revised and "corrected" or "solved", ev.expression, ev.answer))
        elseif ev.kind == "ignored" then
            riddleIgnored += 1
            if riddleIgnored <= 8 then
                log("riddle: not a calculation '" .. tostring(ev.text) .. "'")
            end
        elseif ev.kind == "expired" then
            RiddleState.status = "no calculation came"
            log("riddle dropped: no calculation came")
            if Prep.session == "riddle:" .. ev.session and not detector:hasOpen() and not working then
                releaseWindow()
            end
        end
    end
    Ui.refreshRiddle()
    Ui.refresh()
end

-- Typed in the riddle menu by hand.
local function solveManual(text)
    local answer, expression = Riddle.solve(text or "", Config.Riddle.Decimals)
    if answer then
        RiddleState.expression, RiddleState.answer = expression, answer
        RiddleState.status = "solved by hand"
        rememberRiddle(expression, answer)
    else
        RiddleState.status = "no calculation in that"
    end
    Ui.refreshRiddle()
    return answer
end

local function safeHandle(events)
    if #events == 0 then
        return
    end
    local ok, err = pcall(handleEvents, events)
    if not ok then
        reportError("handleEvents", err)
    end
end

local function safeHandleRiddle(events)
    if #events == 0 then
        return
    end
    local ok, err = pcall(handleRiddleEvents, events)
    if not ok then
        reportError("riddle", err)
    end
end

local function feedSource(key, text)
    local now = os.clock()
    local ok, events = pcall(detector.feed, detector, key, text, now)
    if ok then
        safeHandle(events)
    else
        reportError("detector", events)
    end
    local okRiddle, riddleEvents = pcall(riddleDetector.feed, riddleDetector, key, text, now)
    if okRiddle then
        safeHandleRiddle(riddleEvents)
    else
        reportError("riddle detector", riddleEvents)
    end
end

-- Everything detected so far goes: words, codes, riddles, the prepared CODES window.
-- Settings (AUTO, words per code, riddle auto) stay.
local function resetAll()
    table.clear(queue)
    table.clear(submitted)
    table.clear(ignoredLogged)
    detector = newCodeDetector()
    riddleDetector = newRiddleDetector()
    replyGuardUntil = 0
    lastPress = "none yet"
    releaseWindow()
    Display.words, Display.need, Display.sessionId, Display.lastAdded = {}, Prefs.SubmitAfterWords, nil, nil
    Display.headline, Display.result, Display.code = "WATCHING FOR CODES", "", ""
    setStatus("WATCHING", Theme.Muted)
    RiddleState.status, RiddleState.expression, RiddleState.answer, RiddleState.session = "waiting for \"THE RIDDLE IS\"", "", "", nil
    table.clear(RiddleState.history)
    Ui.setCodeBox("")
    log("RESET ALL: words, codes, riddles and the CODES window cleared (settings kept)")
    Ui.refresh()
    Ui.refreshRiddle()
    Ui.flash(Theme.Warn)
end

--------------------------------------------------------------------------------
-- Text sources
--------------------------------------------------------------------------------

local labelConnections = {}
local watchedCount = 0
local remoteStatus = "UNSET"

local function isTextObject(inst)
    return inst:IsA("TextLabel") or inst:IsA("TextButton")
end

-- A frame around the label: wholly inside the top zone, wholly below it, or unknown.
local function frameZone(frame)
    local size, pos = frame.AbsoluteSize, frame.AbsolutePosition
    if size.X < 1 and size.Y < 1 then
        return nil
    end
    local camera = Workspace.CurrentCamera
    local height = camera and camera.ViewportSize.Y or 0
    if height <= 0 then
        return true
    end
    local limit = height * Config.AnnouncementZone
    if pos.Y + size.Y <= limit then
        return true
    end
    if pos.Y > limit then
        return false
    end
    return nil
end

-- A label that was just created has no size yet, but the banner around it usually has.
local function zoneOf(label)
    local own = inTopZone(label)
    if own ~= nil then
        return own
    end
    local node = label.Parent
    while node and node ~= playerGui and node:IsA("GuiObject") do
        local zone = frameZone(node)
        if zone ~= nil then
            return zone
        end
        node = node.Parent
    end
    return nil
end

local function feedLabel(label, retried)
    if unloaded or not label:IsDescendantOf(playerGui) or isOwn(label) then
        return
    end
    if lastCodesWindow and label:IsDescendantOf(lastCodesWindow) then
        return -- the CODES window itself, not an announcement
    end
    local top = zoneOf(label)
    if top == nil and not retried then
        -- just created: its place on screen is known one frame later
        task.spawn(function()
            RunService.Heartbeat:Wait()
            feedLabel(label, true)
        end)
        return
    end
    if top == false then
        return -- lower on the screen: game messages ("code is SOLD OUT"), not the owner's banner
    end
    feedSource(label, label.Text)
end

local function attachLabel(label, baseline)
    if labelConnections[label] or isOwn(label) then
        return
    end
    labelBirth[label] = baseline and 0 or os.clock()
    labelConnections[label] = label:GetPropertyChangedSignal("Text"):Connect(function()
        feedLabel(label)
    end)
    watchedCount += 1
    label.Destroying:Connect(function()
        local connection = labelConnections[label]
        if connection then
            connection:Disconnect()
            labelConnections[label] = nil
            watchedCount -= 1
        end
        safeHandle(detector:forget(label, os.clock()))
        riddleDetector:forget(label)
    end)
    if baseline then
        -- text that was already on screen when we started is old news
        detector:seed(label, label.Text)
        riddleDetector:seed(label, label.Text)
    else
        -- a label created after startup (cloned per announcement): its text may already be set
        feedLabel(label)
    end
end

local function collectStrings(value, depth, out)
    if #out >= 24 then
        return
    end
    if type(value) == "string" then
        table.insert(out, value)
    elseif type(value) == "table" and depth < 2 then
        for _, inner in pairs(value) do
            collectStrings(inner, depth + 1, out)
        end
    end
end

local function connectAnnouncementRemote()
    local path = Config.GameProfile.AnnouncementRemotePath
    if type(path) ~= "table" then
        remoteStatus = "UNSET"
        return
    end
    local remote = resolvePath(path)
    if not remote or not remote:IsA("RemoteEvent") then
        remoteStatus = "NOT FOUND"
        log("announcement remote not found: " .. table.concat(path, "."))
        return
    end
    remoteStatus = "CONNECTED"
    masterMaid:Give(remote.OnClientEvent:Connect(function(...)
        local strings = {}
        collectStrings(table.pack(...), 0, strings)
        for index, text in ipairs(strings) do
            feedSource("remote:" .. index, text)
        end
    end))
end

local function connectResultListener()
    local path = Config.GameProfile.Redeem.ResultPath
    local remote = resolvePath(path)
    if not remote or not remote:IsA("RemoteEvent") then
        return
    end
    masterMaid:Give(remote.OnClientEvent:Connect(function(...)
        if os.clock() - lastSubmitAt > 15 then
            return
        end
        local parts = {}
        for _, value in ipairs(table.pack(...)) do
            table.insert(parts, describe(value))
        end
        Display.result = "server: " .. table.concat(parts, " ")
        log(Display.result)
        Ui.refresh()
    end))
end

local function findRemoteCandidates()
    local found = 0
    log("scanning ReplicatedStorage for remotes (candidates only, unverified)")
    local ok, descendants = pcall(function()
        return game:GetService("ReplicatedStorage"):GetDescendants()
    end)
    if not ok then
        log("scan failed")
        return
    end
    for _, inst in ipairs(descendants) do
        if inst:IsA("RemoteEvent") or inst:IsA("RemoteFunction") then
            local name = inst.Name:lower()
            if name:find("redeem") or name:find("code") or name:find("announce") or name:find("notif") or name:find("message") then
                found += 1
                if found <= 25 then
                    log(inst.ClassName .. "  " .. inst:GetFullName())
                end
            end
        end
    end
    log(found .. " candidate(s)")
end

-- The GUI sits in its own function too (same local-variable limit).
local buildUi = (function()
--------------------------------------------------------------------------------
-- GUI: small dark-glass panels, 3D buttons that sink when pressed, animated
--------------------------------------------------------------------------------

local Palette = {
    Glass = Color3.fromRGB(15, 10, 12),
    Slab = Color3.fromRGB(6, 3, 4),
    Card = Color3.fromRGB(34, 21, 24),
    Line = Color3.fromRGB(92, 40, 46),
    Field = Color3.fromRGB(9, 6, 7),
    Fire1 = Color3.fromRGB(255, 64, 72),
    Fire2 = Color3.fromRGB(255, 156, 56),
    Mind1 = Color3.fromRGB(150, 96, 255),
    Mind2 = Color3.fromRGB(64, 204, 255),
    Steel = Color3.fromRGB(66, 50, 55),
    Danger = Color3.fromRGB(208, 40, 54),
    Go = Color3.fromRGB(40, 178, 96),
    White = Color3.new(1, 1, 1),
}

local DEPTH = 4 -- height of the 3D edge under buttons and windows
local Ease = Enum.EasingStyle
local Out = Enum.EasingDirection.Out

local function tween(object, seconds, goal, style, direction)
    local t = TweenService:Create(object, TweenInfo.new(seconds, style or Ease.Quad, direction or Out), goal)
    t:Play()
    return t
end

local function create(className, props, children)
    local inst = Instance.new(className)
    local parent = nil
    for key, value in pairs(props) do
        if key == "Parent" then
            parent = value
        else
            inst[key] = value
        end
    end
    if children then
        for _, child in ipairs(children) do
            child.Parent = inst
        end
    end
    if parent then
        inst.Parent = parent
    end
    return inst
end

local function shade(color, amount)
    return color:Lerp(Color3.new(0, 0, 0), amount)
end

local function tint(color, amount)
    return color:Lerp(Color3.new(1, 1, 1), amount)
end

local function corner(radius)
    return create("UICorner", { CornerRadius = UDim.new(0, radius) })
end

local function edge(color, thickness, transparency)
    return create("UIStroke", {
        Color = color,
        Thickness = thickness or 1,
        Transparency = transparency or 0,
        ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
    })
end

local function gradient(colorA, colorB, rotation)
    return create("UIGradient", { Color = ColorSequence.new(colorA, colorB), Rotation = rotation or 0 })
end

-- Light at the top, darker at the bottom: the 3D shading of faces and cards.
local function gloss(bottom)
    return create("UIGradient", {
        Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.fromRGB(bottom or 176, bottom or 176, bottom or 176)),
        Rotation = 90,
    })
end

local function spin(uiGradient, seconds)
    local t = TweenService:Create(uiGradient, TweenInfo.new(seconds or 4, Ease.Linear, Enum.EasingDirection.InOut, -1), { Rotation = 360 })
    t:Play()
    return t
end

local function shimmer(uiGradient, seconds)
    uiGradient.Offset = Vector2.new(-1, 0)
    local t = TweenService:Create(uiGradient, TweenInfo.new(seconds or 2.4, Ease.Sine, Enum.EasingDirection.InOut, -1, true), { Offset = Vector2.new(1, 0) })
    t:Play()
    return t
end

local function viewport()
    local camera = Workspace.CurrentCamera
    return camera and camera.ViewportSize or Vector2.new(1280, 720)
end

local function isPointerInput(input)
    return input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch
end

local function isPointerMove(input)
    return input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch
end

local function clampToScreen(frame)
    local vp = viewport()
    local size = frame.AbsoluteSize
    local x = math.clamp(frame.Position.X.Offset, 0, math.max(0, vp.X - math.min(size.X, vp.X)))
    local y = math.clamp(frame.Position.Y.Offset, 0, math.max(0, vp.Y - 40))
    frame.Position = UDim2.fromOffset(x, y)
end

local function makeDraggable(handle, frame)
    local dragging, dragStart, startPos = false, nil, nil
    handle.InputBegan:Connect(function(input)
        if isPointerInput(input) then
            dragging = true
            dragStart = input.Position
            startPos = frame.Position
        end
    end)
    masterMaid:Give(UserInputService.InputChanged:Connect(function(input)
        if dragging and isPointerMove(input) then
            local delta = input.Position - dragStart
            frame.Position = UDim2.fromOffset(startPos.X.Offset + delta.X, startPos.Y.Offset + delta.Y)
            clampToScreen(frame)
        end
    end))
    masterMaid:Give(UserInputService.InputEnded:Connect(function(input)
        if isPointerInput(input) then
            dragging = false
        end
    end))
end

local function label(parent, props, children)
    local base = {
        BackgroundTransparency = 1,
        Font = Enum.Font.GothamMedium,
        TextSize = 11,
        TextColor3 = Theme.Text,
        TextXAlignment = Enum.TextXAlignment.Left,
        TextTruncate = Enum.TextTruncate.AtEnd,
        Parent = parent,
    }
    for key, value in pairs(props) do
        base[key] = value
    end
    return create("TextLabel", base, children)
end

-- A coloured face resting on a darker base. Hover lifts it, press sinks it onto the base,
-- release springs it back with a ripple.
local function button3D(parent, text, props)
    props = props or {}
    local radius = props.Radius or 8
    local api = { color = props.Color or Palette.Steel }
    local holder = create("Frame", {
        Name = props.Name or "Button3D",
        BackgroundTransparency = 1,
        Size = props.Size or UDim2.new(1, 0, 0, 30),
        Position = props.Position or UDim2.new(),
        AnchorPoint = props.AnchorPoint or Vector2.new(0, 0),
        LayoutOrder = props.LayoutOrder or 0,
        Parent = parent,
    })
    local base = create("Frame", {
        Name = "Base",
        BackgroundColor3 = shade(api.color, 0.58),
        BorderSizePixel = 0,
        Position = UDim2.new(0, 0, 0, DEPTH),
        Size = UDim2.new(1, 0, 1, -DEPTH),
        Parent = holder,
    }, { corner(radius) })
    local face = create("TextButton", {
        Name = "Face",
        Text = text,
        Font = props.Font or Enum.Font.GothamBold,
        TextSize = props.TextSize or 11,
        TextColor3 = props.TextColor or Palette.White,
        TextStrokeColor3 = Color3.new(0, 0, 0),
        TextStrokeTransparency = 0.72,
        AutoButtonColor = false,
        BackgroundColor3 = api.color,
        BorderSizePixel = 0,
        ClipsDescendants = true,
        Size = UDim2.new(1, 0, 1, -DEPTH),
        Parent = holder,
    }, { corner(radius), gloss(170), edge(Palette.White, 1, 0.8) })
    local hovering, pressed = false, false
    local function settle()
        local y = pressed and DEPTH - 1 or (hovering and -1 or 0)
        tween(face, 0.07, { Position = UDim2.new(0, 0, 0, y) })
        tween(face, 0.12, { BackgroundColor3 = hovering and tint(api.color, 0.14) or api.color })
    end
    face.MouseEnter:Connect(function()
        hovering = true
        settle()
    end)
    face.MouseLeave:Connect(function()
        hovering, pressed = false, false
        settle()
    end)
    face.MouseButton1Down:Connect(function()
        pressed = true
        settle()
    end)
    face.MouseButton1Up:Connect(function()
        pressed = false
        settle()
    end)
    face.Activated:Connect(function()
        local span = math.max(face.AbsoluteSize.X, face.AbsoluteSize.Y) * 1.7
        local ripple = create("Frame", {
            AnchorPoint = Vector2.new(0.5, 0.5),
            Position = UDim2.fromScale(0.5, 0.5),
            Size = UDim2.fromOffset(0, 0),
            BackgroundColor3 = Palette.White,
            BackgroundTransparency = 0.6,
            BorderSizePixel = 0,
            Parent = face,
        }, { corner(999) })
        tween(ripple, 0.35, { Size = UDim2.fromOffset(span, span), BackgroundTransparency = 1 })
        task.delay(0.36, function()
            ripple:Destroy()
        end)
    end)
    function api.setColor(color)
        if api.color == color then
            return
        end
        api.color = color
        base.BackgroundColor3 = shade(color, 0.58)
        settle()
    end
    function api.setText(newText)
        face.Text = newText
    end
    api.holder, api.face, api.Activated = holder, face, face.Activated
    return api
end

-- Pill switch with a knob that springs across.
local function toggle(parent, props)
    local on = props.Value == true
    local track = create("TextButton", {
        Text = "",
        AutoButtonColor = false,
        AnchorPoint = Vector2.new(1, 0.5),
        Position = props.Position or UDim2.new(1, -10, 0.5, 0),
        Size = UDim2.fromOffset(38, 20),
        BackgroundColor3 = Palette.White,
        BorderSizePixel = 0,
        Parent = parent,
    }, { corner(10), edge(Palette.White, 1, 0.82) })
    local fill = create("UIGradient", { Rotation = 0, Parent = track })
    local knob = create("Frame", {
        AnchorPoint = Vector2.new(0, 0.5),
        Size = UDim2.fromOffset(16, 16),
        Position = UDim2.new(0, 2, 0.5, 0),
        BackgroundColor3 = Palette.White,
        BorderSizePixel = 0,
        Parent = track,
    }, { corner(8), gloss(210), edge(Color3.new(0, 0, 0), 1, 0.65) })
    local api = { track = track }
    local function paint(animated)
        fill.Color = on and ColorSequence.new(props.Accent1 or Palette.Fire1, props.Accent2 or Palette.Fire2)
            or ColorSequence.new(Color3.fromRGB(78, 62, 66), Color3.fromRGB(52, 40, 44))
        local goal = on and UDim2.new(1, -18, 0.5, 0) or UDim2.new(0, 2, 0.5, 0)
        if animated then
            tween(knob, 0.2, { Position = goal }, Ease.Back)
        else
            knob.Position = goal
        end
    end
    track.Activated:Connect(function()
        on = not on
        paint(true)
        if props.OnChange then
            props.OnChange(on)
        end
    end)
    function api.set(value)
        if on ~= value then
            on = value
            paint(true)
        end
    end
    paint(false)
    return api
end

-- "-" value "+": the value pops when it changes.
local function stepper(parent, props)
    local holder = create("Frame", {
        AnchorPoint = Vector2.new(1, 0.5),
        Position = UDim2.new(1, -8, 0.5, 2),
        Size = UDim2.fromOffset(92, 26),
        BackgroundTransparency = 1,
        Parent = parent,
    })
    local minus = button3D(holder, "-", { Size = UDim2.fromOffset(26, 26), TextSize = 15, Font = Enum.Font.GothamBlack })
    local value = label(holder, {
        Text = tostring(props.Value),
        Font = Enum.Font.GothamBlack,
        TextSize = 16,
        TextColor3 = Palette.White,
        TextXAlignment = Enum.TextXAlignment.Center,
        Position = UDim2.fromOffset(28, 0),
        Size = UDim2.fromOffset(36, 22),
    })
    gradient(Palette.Fire2, Palette.Fire1, 90).Parent = value
    local pop = create("UIScale", { Parent = value })
    local plus = button3D(holder, "+", { Size = UDim2.fromOffset(26, 26), Position = UDim2.fromOffset(66, 0), TextSize = 15, Font = Enum.Font.GothamBlack })
    minus.Activated:Connect(function()
        props.OnChange(-1)
    end)
    plus.Activated:Connect(function()
        props.OnChange(1)
    end)
    return {
        set = function(newValue)
            local text = tostring(newValue)
            if value.Text ~= text then
                value.Text = text
                pop.Scale = 1.4
                tween(pop, 0.28, { Scale = 1 }, Ease.Back)
            end
        end,
    }
end

local function card(parent, height, order)
    return create("Frame", {
        Size = UDim2.new(1, 0, 0, height),
        BackgroundColor3 = Palette.Card,
        BackgroundTransparency = 0.1,
        BorderSizePixel = 0,
        LayoutOrder = order,
        Parent = parent,
    }, { corner(10), gloss(196), edge(Palette.Line, 1, 0.4) })
end

local function field(parent, props)
    local box = create("TextBox", {
        Text = "",
        PlaceholderText = props.Placeholder or "",
        PlaceholderColor3 = Theme.Muted,
        ClearTextOnFocus = false,
        Font = Enum.Font.GothamBold,
        TextSize = 12,
        TextColor3 = Palette.White,
        TextXAlignment = Enum.TextXAlignment.Left,
        BackgroundColor3 = Palette.Field,
        BorderSizePixel = 0,
        Position = props.Position or UDim2.fromOffset(8, 8),
        Size = props.Size or UDim2.new(1, -16, 0, 26),
        Parent = parent,
    }, { corner(7), create("UIPadding", { PaddingLeft = UDim.new(0, 8), PaddingRight = UDim.new(0, 8) }) })
    local line = edge(Palette.Line, 1, 0.1)
    line.Parent = box
    box.Focused:Connect(function()
        tween(line, 0.15, { Color = props.Accent or Palette.Fire2, Thickness = 1.5 })
    end)
    box.FocusLost:Connect(function()
        tween(line, 0.2, { Color = Palette.Line, Thickness = 1 })
    end)
    return box
end

-- A window resting on a dark slab (3D), with an animated gradient edge. Opens with a spring.
local function makeWindow(gui, props)
    local holder = create("Frame", {
        Name = props.Name,
        Size = UDim2.fromOffset(props.Width, props.Height + DEPTH + 2),
        Position = props.Position,
        BackgroundTransparency = 1,
        Visible = false,
        Parent = gui,
    })
    local scale = create("UIScale", { Parent = holder })
    create("Frame", {
        Name = "Slab",
        BackgroundColor3 = Palette.Slab,
        BackgroundTransparency = 0.15,
        BorderSizePixel = 0,
        Position = UDim2.fromOffset(0, DEPTH + 2),
        Size = UDim2.new(1, 0, 1, -(DEPTH + 2)),
        Parent = holder,
    }, { corner(14) })
    local frame = create("Frame", {
        Name = "Face",
        BackgroundColor3 = Palette.Glass,
        BackgroundTransparency = 0.06,
        BorderSizePixel = 0,
        ClipsDescendants = true,
        Size = UDim2.new(1, 0, 1, -(DEPTH + 2)),
        Parent = holder,
    }, { corner(14) })
    local ring = edge(Palette.White, 1.5, 0)
    ring.Parent = frame
    local ringGradient = gradient(props.Accent1, props.Accent2)
    ringGradient.Parent = ring
    spin(ringGradient, 5)
    local header = create("Frame", { Size = UDim2.new(1, 0, 0, 34), BackgroundTransparency = 1, Parent = frame })
    local title = label(header, {
        Text = props.Title,
        Font = Enum.Font.GothamBlack,
        TextSize = 13,
        TextColor3 = Palette.White,
        Position = UDim2.fromOffset(12, 0),
        Size = UDim2.new(1, -52, 1, 0),
    })
    gradient(props.Accent1, props.Accent2).Parent = title
    local close = button3D(header, "X", {
        Size = UDim2.fromOffset(24, 26),
        Position = UDim2.new(1, -10, 0, 4),
        AnchorPoint = Vector2.new(1, 0),
        TextSize = 11,
        Font = Enum.Font.GothamBlack,
    })
    local glow = create("Frame", {
        Position = UDim2.new(0, 12, 1, -1),
        Size = UDim2.new(1, -24, 0, 1),
        BackgroundColor3 = Palette.White,
        BorderSizePixel = 0,
        Parent = header,
    })
    create("UIGradient", {
        Color = ColorSequence.new(props.Accent1, props.Accent2),
        Transparency = NumberSequence.new({
            NumberSequenceKeypoint.new(0, 1),
            NumberSequenceKeypoint.new(0.5, 0),
            NumberSequenceKeypoint.new(1, 1),
        }),
        Parent = glow,
    })
    makeDraggable(header, holder)
    local content = create("ScrollingFrame", {
        Position = UDim2.fromOffset(0, 36),
        Size = UDim2.new(1, 0, 1, -36),
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        ScrollBarThickness = 2,
        ScrollBarImageColor3 = props.Accent1,
        AutomaticCanvasSize = Enum.AutomaticSize.Y,
        CanvasSize = UDim2.new(),
        Parent = frame,
    }, {
        create("UIListLayout", { Padding = UDim.new(0, 7), SortOrder = Enum.SortOrder.LayoutOrder }),
        create("UIPadding", {
            PaddingTop = UDim.new(0, 4),
            PaddingBottom = UDim.new(0, 10),
            PaddingLeft = UDim.new(0, 10),
            PaddingRight = UDim.new(0, 10),
        }),
    })
    local api = { holder = holder, content = content }
    local generation = 0
    function api.open()
        generation += 1
        if holder.Visible then
            return
        end
        holder.Visible = true
        clampToScreen(holder)
        scale.Scale = 0.82
        frame.BackgroundTransparency = 0.6
        tween(scale, 0.26, { Scale = 1 }, Ease.Back)
        tween(frame, 0.2, { BackgroundTransparency = 0.06 })
    end
    function api.hide()
        if not holder.Visible then
            return
        end
        generation += 1
        local mine = generation
        tween(scale, 0.12, { Scale = 0.88 }, Ease.Quad, Enum.EasingDirection.In)
        task.delay(0.12, function()
            if generation == mine then
                holder.Visible = false
                scale.Scale = 1
            end
        end)
    end
    function api.toggle()
        if holder.Visible then
            api.hide()
        else
            api.open()
        end
    end
    close.Activated:Connect(api.hide)
    return api
end

local function setAutoSubmit(value)
    Prefs.AutoSubmit = value
    savePrefs()
    log("AUTO SUBMIT " .. (value and "ON" or "OFF"))
    Ui.refresh()
end

local function setWordCount(value)
    Prefs.SubmitAfterWords = math.clamp(value, SettingsLogic.MinWords, SettingsLogic.MaxWords)
    Display.need = Prefs.SubmitAfterWords
    savePrefs()
    log("WORDS PER CODE " .. Prefs.SubmitAfterWords)
    Ui.refresh()
end

local function setRiddleAuto(value)
    Prefs.RiddleAuto = value
    savePrefs()
    log("RIDDLE AUTO " .. (value and "ON" or "OFF"))
    Ui.refreshRiddle()
end

local function mountGui(gui)
    local candidates = {}
    local okHui, hui = pcall(function()
        return gethui and gethui()
    end)
    if okHui and hui then
        table.insert(candidates, hui)
    end
    if okCore and CoreGui then
        table.insert(candidates, CoreGui)
    end
    table.insert(candidates, playerGui)
    for _, parent in ipairs(candidates) do
        local ok = pcall(function()
            gui.Parent = parent
        end)
        if ok and gui.Parent == parent then
            return true
        end
    end
    return false
end

---------------------------------------------------------------- ANNOUNCE: test banner, only on this screen

local TestBanner = { hideToken = 0 }

local function ownerUserId()
    if TestBanner.ownerId then
        return TestBanner.ownerId
    end
    local name = Config.OwnerNames[1]
    if not name then
        return nil
    end
    local wanted = name:lower()
    for _, player in ipairs(Players:GetPlayers()) do
        if player.Name:lower() == wanted or (player.DisplayName or ""):lower() == wanted then
            TestBanner.ownerId = player.UserId
            return player.UserId
        end
    end
    local ok, id = pcall(function()
        return Players:GetUserIdFromNameAsync(name)
    end)
    if ok and type(id) == "number" then
        TestBanner.ownerId = id
        return id
    end
    return nil
end

-- Built like the owner's banner: dark bar, his picture, purple name, white text. It lives in
-- PlayerGui, outside this script's own window, so the sniper reads it like a real one.
-- Nothing is sent to the server: nobody else sees it.
local function buildTestBanner()
    local height = math.clamp(math.floor(viewport().Y * 0.075), 44, 84)
    local gui = create("ScreenGui", {
        Name = "FCR_TestAnnouncement",
        ResetOnSpawn = false,
        IgnoreGuiInset = true,
        DisplayOrder = 40,
        Parent = playerGui,
    })
    masterMaid:Give(gui)
    local banner = create("Frame", {
        Name = "Banner",
        AnchorPoint = Vector2.new(0.5, 0),
        Position = UDim2.new(0.5, 0, 0.2, 0),
        Size = UDim2.fromOffset(0, height),
        AutomaticSize = Enum.AutomaticSize.X,
        BackgroundColor3 = Color3.fromRGB(8, 8, 10),
        BackgroundTransparency = 0.3,
        BorderSizePixel = 0,
        Visible = false,
        Parent = gui,
    }, {
        corner(math.floor(height * 0.22)),
        create("UIPadding", {
            PaddingLeft = UDim.new(0, math.floor(height * 0.22)),
            PaddingRight = UDim.new(0, math.floor(height * 0.35)),
        }),
        create("UIListLayout", {
            FillDirection = Enum.FillDirection.Horizontal,
            VerticalAlignment = Enum.VerticalAlignment.Center,
            Padding = UDim.new(0, math.floor(height * 0.18)),
            SortOrder = Enum.SortOrder.LayoutOrder,
        }),
    })
    local avatar = create("ImageLabel", {
        Name = "Avatar",
        Size = UDim2.fromOffset(height - 8, height - 8),
        BackgroundTransparency = 1,
        Image = "",
        LayoutOrder = 1,
        Parent = banner,
    })
    local message = create("TextLabel", {
        Name = "Message",
        AutomaticSize = Enum.AutomaticSize.X,
        Size = UDim2.fromOffset(0, height),
        BackgroundTransparency = 1,
        Font = Enum.Font.FredokaOne,
        TextSize = math.floor(height * 0.52),
        TextColor3 = Color3.new(1, 1, 1),
        TextStrokeColor3 = Color3.new(0, 0, 0),
        TextStrokeTransparency = 0.45,
        RichText = true,
        Text = "",
        LayoutOrder = 2,
        Parent = banner,
    })
    TestBanner.gui, TestBanner.banner, TestBanner.message = gui, banner, message
    TestBanner.pop = create("UIScale", { Parent = banner })
    task.spawn(function()
        local id = ownerUserId()
        if not id then
            log("ANNOUNCE: owner picture not found, using yours")
            id = LocalPlayer.UserId
        end
        avatar.Image = string.format("rbxthumb://type=AvatarHeadShot&id=%d&w=150&h=150", id)
    end)
end

local function escapeRich(text)
    return (text:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"))
end

local function sendTestAnnouncement(text)
    local message = Parser.clean(text or "")
    if message == "" then
        return false
    end
    if not (TestBanner.gui and TestBanner.gui.Parent) then
        buildTestBanner()
    end
    local name = Config.OwnerNames[1] or "Owner"
    local color = Config.TestAnnounce.NameColor
    local hex = string.format("#%02X%02X%02X", math.floor(color.R * 255 + 0.5), math.floor(color.G * 255 + 0.5),
        math.floor(color.B * 255 + 0.5))
    local banner = TestBanner.banner
    if not banner.Visible then
        banner.Visible = true
        TestBanner.pop.Scale = 0.86
        tween(TestBanner.pop, 0.25, { Scale = 1 }, Ease.Back)
    end
    TestBanner.message.Text = string.format('<font color="%s">%s:</font> %s', hex, escapeRich(name), escapeRich(message))
    TestBanner.hideToken += 1
    local token = TestBanner.hideToken
    task.delay(Config.TestAnnounce.Seconds, function()
        if TestBanner.hideToken == token and banner.Parent then
            banner.Visible = false
        end
    end)
    log("ANNOUNCE (only on your screen): " .. name .. ": " .. message)
    return true
end

local function buildUi()
    local vp = viewport()
    local gui = create("ScreenGui", {
        Name = "FireCodeRedeemer",
        ResetOnSpawn = false,
        IgnoreGuiInset = true,
        DisplayOrder = 1000,
        ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
    })
    pcall(function()
        gui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
    end)
    ownGui = gui
    masterMaid:Give(gui)

    ---------------------------------------------------------------- floating panel
    local panelWidth = 238
    local panel = create("Frame", {
        Name = "DetectionPanel",
        Size = UDim2.fromOffset(panelWidth, 0),
        AutomaticSize = Enum.AutomaticSize.Y,
        Position = UDim2.fromOffset(math.max(12, vp.X - panelWidth - 12), 12),
        BackgroundColor3 = Palette.Glass,
        BackgroundTransparency = 0.08,
        BorderSizePixel = 0,
        Parent = gui,
    }, {
        corner(12),
        create("UIPadding", {
            PaddingTop = UDim.new(0, 4),
            PaddingBottom = UDim.new(0, 9),
            PaddingLeft = UDim.new(0, 9),
            PaddingRight = UDim.new(0, 9),
        }),
        create("UIListLayout", { Padding = UDim.new(0, 5), SortOrder = Enum.SortOrder.LayoutOrder }),
    })
    local panelEdge = edge(Palette.Fire1, 1.5, 0.15)
    panelEdge.Parent = panel

    local accent = create("Frame", {
        Name = "Accent",
        Size = UDim2.new(1, 0, 0, 3),
        BackgroundColor3 = Palette.White,
        BorderSizePixel = 0,
        LayoutOrder = 0,
        Parent = panel,
    }, { corner(2) })
    local accentGradient = create("UIGradient", {
        Color = ColorSequence.new({
            ColorSequenceKeypoint.new(0, Palette.Fire1),
            ColorSequenceKeypoint.new(0.5, Palette.Fire2),
            ColorSequenceKeypoint.new(1, Palette.Fire1),
        }),
        Parent = accent,
    })
    shimmer(accentGradient, 2.2)

    local header = create("Frame", {
        Name = "Header",
        Size = UDim2.new(1, 0, 0, 24),
        BackgroundTransparency = 1,
        LayoutOrder = 1,
        Parent = panel,
    })
    label(header, { Text = "🔥", TextSize = 14, Size = UDim2.fromOffset(18, 24) })
    local panelTitle = label(header, {
        Text = "FIRE CODE",
        Font = Enum.Font.GothamBlack,
        TextSize = 12,
        TextColor3 = Palette.White,
        Position = UDim2.fromOffset(20, 0),
        Size = UDim2.fromOffset(72, 24),
    })
    gradient(Palette.Fire2, Palette.Fire1).Parent = panelTitle
    local dot = create("Frame", {
        AnchorPoint = Vector2.new(0, 0.5),
        Position = UDim2.new(0, 94, 0.5, 0),
        Size = UDim2.fromOffset(7, 7),
        BackgroundColor3 = Theme.Good,
        BorderSizePixel = 0,
        Parent = header,
    }, { corner(4) })
    local halo = create("Frame", {
        AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.fromScale(0.5, 0.5),
        Size = UDim2.fromOffset(7, 7),
        BackgroundColor3 = Theme.Good,
        BackgroundTransparency = 0.35,
        BorderSizePixel = 0,
        Parent = dot,
    }, { corner(9) })
    TweenService:Create(halo, TweenInfo.new(1.2, Ease.Quad, Out, -1), { Size = UDim2.fromOffset(19, 19), BackgroundTransparency = 1 }):Play()
    local autoPill = button3D(header, "AUTO", {
        Size = UDim2.fromOffset(62, 24),
        Position = UDim2.new(1, -46, 0, 0),
        AnchorPoint = Vector2.new(1, 0),
        TextSize = 10,
        Font = Enum.Font.GothamBlack,
        Color = Palette.Go,
    })
    local menuButton = button3D(header, "MENU", {
        Size = UDim2.fromOffset(42, 24),
        Position = UDim2.new(1, 0, 0, 0),
        AnchorPoint = Vector2.new(1, 0),
        TextSize = 10,
        Font = Enum.Font.GothamBlack,
        Color = Palette.Fire1,
    })
    makeDraggable(header, panel)

    local headline = label(panel, {
        Text = "WATCHING FOR CODES",
        Font = Enum.Font.GothamBlack,
        TextSize = 10,
        TextColor3 = Theme.Muted,
        Size = UDim2.new(1, 0, 0, 12),
        LayoutOrder = 2,
    })
    local chipHolder = create("Frame", {
        Name = "Chips",
        Size = UDim2.new(1, 0, 0, 22),
        AutomaticSize = Enum.AutomaticSize.Y,
        BackgroundTransparency = 1,
        LayoutOrder = 3,
        Parent = panel,
    }, {
        create("UIListLayout", {
            FillDirection = Enum.FillDirection.Horizontal,
            Wraps = true,
            Padding = UDim.new(0, 5),
            SortOrder = Enum.SortOrder.LayoutOrder,
        }),
    })
    local statusLabel = label(panel, {
        Text = "WATCHING",
        Font = Enum.Font.GothamBold,
        TextSize = 10,
        Size = UDim2.new(1, 0, 0, 12),
        LayoutOrder = 4,
    })
    local resultLabel = label(panel, {
        Text = "",
        Font = Enum.Font.GothamMedium,
        TextSize = 10,
        TextColor3 = Theme.Muted,
        Size = UDim2.new(1, 0, 0, 12),
        LayoutOrder = 5,
    })
    local riddleLine = label(panel, {
        Text = "",
        Font = Enum.Font.GothamBold,
        TextSize = 10,
        TextColor3 = Palette.White,
        Size = UDim2.new(1, 0, 0, 12),
        Visible = false,
        LayoutOrder = 6,
    })
    gradient(Palette.Mind1, Palette.Mind2).Parent = riddleLine

    ---------------------------------------------------------------- main window
    local main = makeWindow(gui, {
        Name = "MainWindow",
        Title = "🔥 FIRE CODE REDEEMER",
        Width = 286,
        Height = math.min(432, math.max(260, vp.Y - 40)),
        Position = UDim2.fromOffset(math.max(12, math.floor(vp.X / 2 - 143)), math.max(12, math.floor(vp.Y / 2 - 220))),
        Accent1 = Palette.Fire1,
        Accent2 = Palette.Fire2,
    })
    local content = main.content

    local autoCard = card(content, 38, 1)
    label(autoCard, { Text = "AUTO SUBMIT", Font = Enum.Font.GothamBlack, TextSize = 11, Position = UDim2.fromOffset(10, 4), Size = UDim2.new(1, -70, 0, 16) })
    label(autoCard, { Text = "codes from the owner's banner", TextSize = 9, TextColor3 = Theme.Muted, Position = UDim2.fromOffset(10, 19), Size = UDim2.new(1, -70, 0, 12) })
    local autoToggle = toggle(autoCard, { Value = Prefs.AutoSubmit, OnChange = setAutoSubmit })

    local wordsCard = card(content, 40, 2)
    label(wordsCard, { Text = "WORDS PER CODE", Font = Enum.Font.GothamBlack, TextSize = 11, Position = UDim2.fromOffset(10, 5), Size = UDim2.new(1, -110, 0, 16) })
    label(wordsCard, { Text = "glued in capitals", TextSize = 9, TextColor3 = Theme.Muted, Position = UDim2.fromOffset(10, 20), Size = UDim2.new(1, -110, 0, 12) })
    local wordsStepper = stepper(wordsCard, {
        Value = Prefs.SubmitAfterWords,
        OnChange = function(delta)
            setWordCount(Prefs.SubmitAfterWords + delta)
        end,
    })

    local codeCard = card(content, 76, 3)
    local codeBox = field(codeCard, { Placeholder = "code (sent as typed)" })
    local submitNow = button3D(codeCard, "SUBMIT NOW", {
        Position = UDim2.fromOffset(8, 40),
        Size = UDim2.new(0.62, -10, 0, 30),
        Color = Palette.Go,
        Font = Enum.Font.GothamBlack,
    })
    local copyButton = button3D(codeCard, "COPY", {
        Position = UDim2.new(0.62, 2, 0, 40),
        Size = UDim2.new(0.38, -10, 0, 30),
        Font = Enum.Font.GothamBlack,
    })

    local announceCard = card(content, 66, 4)
    label(announceCard, { Text = "ANNOUNCE", Font = Enum.Font.GothamBlack, TextSize = 11, Position = UDim2.fromOffset(10, 5), Size = UDim2.fromOffset(70, 16) })
    label(announceCard, {
        Text = "test banner, only on your screen",
        TextSize = 9,
        TextColor3 = Theme.Muted,
        Position = UDim2.fromOffset(78, 7),
        Size = UDim2.new(1, -88, 0, 12),
    })
    local announceBox = field(announceCard, {
        Placeholder = "THE CODE IS / WE / 12000 + 5000",
        Position = UDim2.fromOffset(8, 27),
        Size = UDim2.new(0.7, -12, 0, 28),
        Accent = Palette.Fire2,
    })
    local sendButton = button3D(announceCard, "SEND", {
        Position = UDim2.new(0.7, 0, 0, 27),
        Size = UDim2.new(0.3, -8, 0, 32),
        Color = Palette.Fire1,
        TextSize = 12,
        Font = Enum.Font.GothamBlack,
    })

    local riddleButton = button3D(content, "🧠  OPEN THE RIDDLE MENU", {
        Size = UDim2.new(1, 0, 0, 36),
        Color = Palette.Mind1,
        TextSize = 12,
        Font = Enum.Font.GothamBlack,
        LayoutOrder = 5,
    })
    local resetButton = button3D(content, "RESET ALL", {
        Size = UDim2.new(1, 0, 0, 32),
        Color = Palette.Danger,
        TextSize = 12,
        Font = Enum.Font.GothamBlack,
        LayoutOrder = 6,
    })

    local infoCard = card(content, 62, 7)
    local infoLabel = label(infoCard, {
        Text = "",
        Font = Enum.Font.GothamMedium,
        TextSize = 10,
        TextColor3 = Theme.Muted,
        TextWrapped = true,
        TextTruncate = Enum.TextTruncate.None,
        TextYAlignment = Enum.TextYAlignment.Top,
        Position = UDim2.fromOffset(10, 6),
        Size = UDim2.new(1, -20, 1, -10),
    })

    local logCard = card(content, 112, 8)
    local logLabel = label(logCard, {
        Text = "",
        Font = Enum.Font.Code,
        TextSize = 10,
        TextColor3 = Theme.Muted,
        TextWrapped = true,
        TextTruncate = Enum.TextTruncate.None,
        TextYAlignment = Enum.TextYAlignment.Bottom,
        Position = UDim2.fromOffset(8, 5),
        Size = UDim2.new(1, -16, 1, -10),
    })

    local actions = create("Frame", { Size = UDim2.new(1, 0, 0, 30), BackgroundTransparency = 1, LayoutOrder = 9, Parent = content })
    local scanButton = button3D(actions, "SCAN", { Size = UDim2.new(1 / 3, -4, 1, 0), TextSize = 10, Font = Enum.Font.GothamBlack })
    local copyLogButton = button3D(actions, "COPY LOG", {
        Position = UDim2.new(1 / 3, 2, 0, 0),
        Size = UDim2.new(1 / 3, -4, 1, 0),
        TextSize = 10,
        Font = Enum.Font.GothamBlack,
    })
    local unloadButton = button3D(actions, "UNLOAD", {
        Position = UDim2.new(2 / 3, 4, 0, 0),
        Size = UDim2.new(1 / 3, -4, 1, 0),
        TextSize = 10,
        Font = Enum.Font.GothamBlack,
        Color = shade(Palette.Danger, 0.25),
    })

    ---------------------------------------------------------------- riddle window
    local riddle = makeWindow(gui, {
        Name = "RiddleWindow",
        Title = "🧠 RIDDLE AI",
        Width = 268,
        Height = math.min(372, math.max(260, vp.Y - 40)),
        Position = UDim2.fromOffset(math.max(12, math.floor(vp.X / 2 + 150)), math.max(12, math.floor(vp.Y / 2 - 200))),
        Accent1 = Palette.Mind1,
        Accent2 = Palette.Mind2,
    })
    local rContent = riddle.content

    local riddleAutoCard = card(rContent, 38, 1)
    label(riddleAutoCard, { Text = "AUTO SOLVE + SUBMIT", Font = Enum.Font.GothamBlack, TextSize = 11, Position = UDim2.fromOffset(10, 4), Size = UDim2.new(1, -70, 0, 16) })
    label(riddleAutoCard, { Text = "after \"THE RIDDLE IS\" / \"RIDDLE IS\"", TextSize = 9, TextColor3 = Theme.Muted, Position = UDim2.fromOffset(10, 19), Size = UDim2.new(1, -70, 0, 12) })
    local riddleToggle = toggle(riddleAutoCard, {
        Value = Prefs.RiddleAuto,
        Accent1 = Palette.Mind1,
        Accent2 = Palette.Mind2,
        OnChange = setRiddleAuto,
    })

    local answerCard = card(rContent, 98, 2)
    label(answerCard, { Text = "LAST RIDDLE", Font = Enum.Font.GothamBlack, TextSize = 9, TextColor3 = Theme.Muted, Position = UDim2.fromOffset(10, 6), Size = UDim2.new(1, -20, 0, 12) })
    local riddleExpression = label(answerCard, {
        Text = "waiting for \"THE RIDDLE IS\"",
        Font = Enum.Font.GothamBold,
        TextSize = 11,
        TextColor3 = Theme.Text,
        Position = UDim2.fromOffset(10, 19),
        Size = UDim2.new(1, -20, 0, 14),
    })
    local riddleAnswer = label(answerCard, {
        Text = "-",
        Font = Enum.Font.GothamBlack,
        TextSize = 28,
        TextColor3 = Palette.White,
        TextXAlignment = Enum.TextXAlignment.Center,
        Position = UDim2.fromOffset(10, 34),
        Size = UDim2.new(1, -20, 0, 34),
    })
    gradient(Palette.Mind1, Palette.Mind2).Parent = riddleAnswer
    local answerPop = create("UIScale", { Parent = riddleAnswer })
    local riddleStatus = label(answerCard, {
        Text = "",
        Font = Enum.Font.GothamMedium,
        TextSize = 9,
        TextColor3 = Theme.Muted,
        TextXAlignment = Enum.TextXAlignment.Center,
        Position = UDim2.fromOffset(10, 72),
        Size = UDim2.new(1, -20, 0, 14),
    })

    local manualCard = card(rContent, 76, 3)
    local riddleBox = field(manualCard, { Placeholder = "12000 + 5000", Accent = Palette.Mind2 })
    local solveButton = button3D(manualCard, "SOLVE", {
        Position = UDim2.fromOffset(8, 40),
        Size = UDim2.new(0.42, -10, 0, 30),
        Color = Palette.Mind1,
        Font = Enum.Font.GothamBlack,
    })
    local solveSubmitButton = button3D(manualCard, "SOLVE + SUBMIT", {
        Position = UDim2.new(0.42, 2, 0, 40),
        Size = UDim2.new(0.58, -10, 0, 30),
        Color = Palette.Go,
        Font = Enum.Font.GothamBlack,
    })

    local historyCard = card(rContent, 86, 4)
    label(historyCard, { Text = "HISTORY", Font = Enum.Font.GothamBlack, TextSize = 9, TextColor3 = Theme.Muted, Position = UDim2.fromOffset(10, 6), Size = UDim2.new(1, -20, 0, 12) })
    local riddleHistory = label(historyCard, {
        Text = "no riddle yet",
        Font = Enum.Font.Code,
        TextSize = 10,
        TextColor3 = Theme.Text,
        TextWrapped = true,
        TextTruncate = Enum.TextTruncate.None,
        TextYAlignment = Enum.TextYAlignment.Top,
        Position = UDim2.fromOffset(10, 20),
        Size = UDim2.new(1, -20, 1, -24),
    })

    ---------------------------------------------------------------- refresh
    local function renderChips()
        for _, child in ipairs(chipHolder:GetChildren()) do
            if child:IsA("GuiObject") then
                child:Destroy()
            end
        end
        local slots = math.max(Display.need, #Display.words)
        for i = 1, slots do
            local word = Display.words[i]
            local chip = create("Frame", {
                AutomaticSize = Enum.AutomaticSize.X,
                Size = UDim2.fromOffset(0, 22),
                BackgroundColor3 = word and Palette.White or Palette.Field,
                BorderSizePixel = 0,
                LayoutOrder = i,
                Parent = chipHolder,
            }, { corner(7), edge(word and Palette.Fire2 or Palette.Line, 1, word and 0.25 or 0.15) })
            if word then
                gradient(Palette.Fire1, shade(Palette.Fire1, 0.4), 90).Parent = chip
            end
            label(chip, {
                Text = word and string.upper(word) or "...",
                Font = Enum.Font.GothamBlack,
                TextSize = 11,
                TextColor3 = word and Palette.White or Theme.Muted,
                TextXAlignment = Enum.TextXAlignment.Center,
                TextStrokeTransparency = word and 0.6 or 1,
                AutomaticSize = Enum.AutomaticSize.X,
                Size = UDim2.fromOffset(0, 22),
                TextTruncate = Enum.TextTruncate.None,
            }, { create("UIPadding", { PaddingLeft = UDim.new(0, 8), PaddingRight = UDim.new(0, 8) }) })
            if word and Display.lastAdded == i then
                local pop = create("UIScale", { Scale = 0.5, Parent = chip })
                tween(pop, 0.22, { Scale = 1 }, Ease.Back)
            end
        end
        Display.lastAdded = nil
    end

    function Ui.refresh()
        if unloaded then
            return
        end
        local active = #Display.words > 0 or Display.sessionId ~= nil
        headline.Text = Display.headline
        headline.TextColor3 = active and Palette.Fire2 or Theme.Muted
        statusLabel.Text = Display.status
        statusLabel.TextColor3 = Display.statusColor
        resultLabel.Text = Display.result
        resultLabel.Visible = Display.result ~= ""
        local dotColor = Display.status == "WATCHING" and Theme.Good or Display.statusColor
        dot.BackgroundColor3, halo.BackgroundColor3 = dotColor, dotColor
        renderChips()
        autoPill.setText(Prefs.AutoSubmit and "AUTO ON" or "AUTO OFF")
        autoPill.setColor(Prefs.AutoSubmit and Palette.Go or Palette.Steel)
        autoToggle.set(Prefs.AutoSubmit)
        wordsStepper.set(Prefs.SubmitAfterWords)
        infoLabel.Text = string.format(
            "Watching %d texts | top %d%% | owner: %s\nRedeem: %s\nLast press: %s\nWindow: %s",
            watchedCount,
            math.floor(Config.AnnouncementZone * 100),
            #Config.OwnerNames > 0 and table.concat(Config.OwnerNames, ", ") or "anyone",
            Config.GameProfile.Redeem.Mode == "remote"
                    and ("remote " .. (type(Config.GameProfile.Redeem.Path) == "table" and "SET" or "UNSET"))
                or "CODES window (Code ici... + Valider)",
            lastPress,
            Prep.state
        )
    end

    function Ui.refreshLog()
        if unloaded then
            return
        end
        local start = math.max(1, #LogLines - 8)
        logLabel.Text = table.concat(LogLines, "\n", start, #LogLines)
    end

    function Ui.setCodeBox(code)
        codeBox.Text = code
    end

    function Ui.flash(color)
        if unloaded then
            return
        end
        panelEdge.Color, panelEdge.Thickness = color, 3
        tween(panelEdge, 0.7, { Color = Palette.Fire1, Thickness = 1.5 })
    end

    local shownAnswer = nil
    function Ui.refreshRiddle()
        if unloaded then
            return
        end
        riddleExpression.Text = RiddleState.expression ~= "" and RiddleState.expression or "waiting for \"THE RIDDLE IS\""
        riddleAnswer.Text = RiddleState.answer ~= "" and RiddleState.answer or "-"
        if RiddleState.answer ~= "" and shownAnswer ~= RiddleState.answer then
            answerPop.Scale = 1.45
            tween(answerPop, 0.3, { Scale = 1 }, Ease.Back)
        end
        shownAnswer = RiddleState.answer
        riddleStatus.Text = RiddleState.status
        riddleHistory.Text = #RiddleState.history > 0 and table.concat(RiddleState.history, "\n") or "no riddle yet"
        riddleToggle.set(Prefs.RiddleAuto)
        if RiddleState.answer ~= "" then
            riddleLine.Text = "🧠 " .. RiddleState.expression .. " = " .. RiddleState.answer
            riddleLine.Visible = true
        elseif RiddleState.session ~= nil then
            riddleLine.Text = "🧠 riddle spotted, waiting for the calculation"
            riddleLine.Visible = true
        else
            riddleLine.Visible = false
        end
    end

    ---------------------------------------------------------------- behaviour
    autoPill.Activated:Connect(function()
        setAutoSubmit(not Prefs.AutoSubmit)
    end)
    menuButton.Activated:Connect(main.toggle)
    riddleButton.Activated:Connect(riddle.open)
    local function sendAnnounce()
        if sendTestAnnouncement(announceBox.Text) then
            announceBox.Text = ""
        end
    end
    sendButton.Activated:Connect(sendAnnounce)
    announceBox.FocusLost:Connect(function(enterPressed)
        if enterPressed then
            sendAnnounce()
        end
    end)
    resetButton.Activated:Connect(function()
        resetAll()
        riddleBox.Text = ""
    end)
    submitNow.Activated:Connect(function()
        local text = Parser.clean(codeBox.Text)
        if text == "" then
            Display.result = "type or detect a code first"
            Ui.refresh()
            return
        end
        enqueueSubmit(text, "manual")
    end)
    copyButton.Activated:Connect(function()
        local text = Parser.clean(codeBox.Text)
        local setClip = setclipboard or toclipboard
        if text ~= "" and setClip then
            pcall(setClip, text)
            Display.result = "copied: " .. text
        elseif text ~= "" then
            Display.result = "clipboard not available in this executor"
        end
        Ui.refresh()
    end)
    scanButton.Activated:Connect(function()
        task.spawn(function()
            local ok, err = pcall(scanCodesGui)
            if not ok then
                reportError("scan", err)
            end
            if Config.GameProfile.Redeem.Mode == "remote" then
                findRemoteCandidates()
            end
            Ui.refresh()
        end)
    end)
    copyLogButton.Activated:Connect(function()
        local setClip = setclipboard or toclipboard
        if setClip and pcall(setClip, table.concat(LogLines, "\n")) then
            Display.result = "log copied (" .. #LogLines .. " lines) - paste it in the chat"
        else
            Display.result = "clipboard not available in this executor"
        end
        Ui.refresh()
    end)
    unloadButton.Activated:Connect(function()
        Unload()
    end)
    solveButton.Activated:Connect(function()
        solveManual(riddleBox.Text)
    end)
    solveSubmitButton.Activated:Connect(function()
        local answer = solveManual(riddleBox.Text)
        if answer then
            enqueueSubmit(answer, "riddle")
        end
    end)
    riddleBox.FocusLost:Connect(function(enterPressed)
        if enterPressed then
            solveManual(riddleBox.Text)
        end
    end)

    masterMaid:Give(UserInputService.InputBegan:Connect(function(input, processed)
        if not processed and input.KeyCode == Config.ToggleKey then
            main.toggle()
        end
    end))

    local camera = Workspace.CurrentCamera
    if camera then
        masterMaid:Give(camera:GetPropertyChangedSignal("ViewportSize"):Connect(function()
            clampToScreen(panel)
            clampToScreen(main.holder)
            clampToScreen(riddle.holder)
        end))
    end

    if not mountGui(gui) then
        warn("[FireCodeRedeemer] could not parent the GUI to gethui / CoreGui / PlayerGui")
    end
    -- entrance: the panel drops in
    local panelPop = create("UIScale", { Scale = 0.7, Parent = panel })
    tween(panelPop, 0.35, { Scale = 1 }, Ease.Back)
    Ui.refresh()
    Ui.refreshLog()
    Ui.refreshRiddle()
end

return buildUi
end)()

--------------------------------------------------------------------------------
-- Lifecycle
--------------------------------------------------------------------------------

Unload = function()
    if unloaded then
        return
    end
    unloaded = true
    for labelObject, connection in pairs(labelConnections) do
        connection:Disconnect()
        labelConnections[labelObject] = nil
    end
    masterMaid:Clean()
    if env.__FCRUnload == Unload then
        env.__FCRUnload = nil
    end
end

if type(env.__FCRUnload) == "function" then
    pcall(env.__FCRUnload)
end
env.__FCRUnload = Unload

local okTests, passed, failed, messages = pcall(Tests.run)
if not okTests then
    warn("[FireCodeRedeemer] detector self-test crashed: " .. tostring(passed))
elseif failed > 0 then
    warn("[FireCodeRedeemer] detector self-test FAILED " .. failed .. " check(s), " .. passed .. " passed")
    for _, message in ipairs(messages) do
        warn("  " .. message)
    end
end

buildUi()
log(string.format("ready. detector self-test: %s", okTests and (failed == 0 and (passed .. " checks passed") or (failed .. " FAILED")) or "crashed"))
log(string.format("reading only the top %d%% of the screen, announcements by %s", math.floor(Config.AnnouncementZone * 100),
    #Config.OwnerNames > 0 and table.concat(Config.OwnerNames, ", ") or "anyone"))
log("riddle mode " .. (Prefs.RiddleAuto and "ON" or "OFF") .. ": \"THE RIDDLE IS\" + a calculation -> the answer is sent")

connectAnnouncementRemote()
if type(Config.GameProfile.Redeem.ResultPath) == "table" then
    connectResultListener()
end

masterMaid:Give(RunService.Heartbeat:Connect(function()
    local now = os.clock()
    local ok, events = pcall(detector.tick, detector, now)
    if ok then
        safeHandle(events)
    else
        reportError("tick", events)
    end
    local okRiddle, riddleEvents = pcall(riddleDetector.tick, riddleDetector, now)
    if okRiddle then
        safeHandleRiddle(riddleEvents)
    else
        reportError("riddle tick", riddleEvents)
    end
end))

masterMaid:Give(playerGui.DescendantAdded:Connect(function(inst)
    if isTextObject(inst) then
        attachLabel(inst, false)
    end
end))

task.spawn(function()
    local count = 0
    for _, inst in ipairs(playerGui:GetDescendants()) do
        if unloaded then
            return
        end
        if isTextObject(inst) then
            attachLabel(inst, true)
        end
        count += 1
        if count % 400 == 0 then
            task.wait()
        end
    end
    log("baseline done, " .. watchedCount .. " text objects watched")
    Ui.refresh()
end)
