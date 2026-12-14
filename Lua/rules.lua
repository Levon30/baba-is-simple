local utils = require("utils")
local contains = utils.contains
local shallowcopy = utils.shallowcopy
local deepcopy = utils.deepcopy

local texttype = {
    NOUN = 0,
    VERB = 1,
    PROPERTY = 2,
    PREFIX = 3,
    NOT = 4,
    LETTER = 5,
    AND = 6,
    INFIX = 7,
    CUSTOM = 8
}

local max_lexers = 1000
-- Multiplicity is unused.
local max_multiplicity = 4095

local _codecheck_cache, parse_sentence_cache


--[[
This replaces the usual codecheck function and replaces the signature to be a bit more straightforward.
The parameters x, y are the coordinates at which the codeunits are checked.
Parameter `forwards` is a boolean that determines whether we check for the start or the end of a
multiletter word. This is relevant because sometimes we want to check whether there is a word
left of a given text (for instance when scanning for firstwords).
If forwards is true, we include all convey units as words, otherwise only receiving convey units.
If verbose is set to true, we return all text units, otherwise we return after the first one.
]]--

local function codecheck_at(x, y, cdir, ignore_end, wordunitresult, forwards, verbose)
    local result = {}
    local letters = false
    local justletters = false

    ignore_end = ignore_end or false
    wordunitresult = wordunitresult or {}
    if forwards == nil then
        forwards = true
    end

    local tileid = x + y * roomsizex

    for _, unit_id in ipairs(unitmap[tileid] or {}) do
        local unit = mmf.newObject(unit_id)
        local width = 1

        if unit.values[TYPE] == texttype.LETTER then
            justletters = true
        elseif unit.flags[DEAD] == false then
            -- If the given unit is text or has word property, add it.
            if unit.strings[UNITTYPE] == "text" then
                table.insert(result, {{unit_id}, width, unit.strings[NAME], unit.values[TYPE], cdir})
            elseif #wordunits > 0 then
                local valid = false

                if wordunitresult[unit_id] ~= nil and wordunitresult[unit_id] == 1 then
                    valid = true
                elseif wordunitresult[unit_id] == nil then
                    for c, d in ipairs(wordunits) do
                        if unit_id == d[1] and testcond(d[2], d[1]) then
                            valid = true
                            break
                        end
                    end
                end

                if valid then
                    table.insert(result, {{unit_id}, width, unit.strings[UNITNAME], unit.values[TYPE], cdir})
                end
            end
        end

        if not verbose and #result > 0 then
            return result
        end
    end

    --[[
    letterunits_map has 2 entries for every multiletter word:
    One indexed with the tileid at the start of the word, one at the end.
    Going forwards, we only care about multiletter words that start on this tile_id.
    Going backwards, we conly care about those that end here.
    ]]--
    for _, w in ipairs(letterunits_map[tileid] or {}) do
        local is_start = w[3] + w[4] * roomsizex == tileid
        if is_start == forwards then

            local unitids = w[7]
            local width = w[6]
            local word = w[1]
            local wtype = w[2]
            local dir = w[5]

            if string.len(word) > 5 and string.sub(word, 1, 5) == "text_" then
                word = string.sub(w[1], 6)
            end

            local valid = true
            if ignore_end and (x ~= w[3] or y ~= w[4]) and width > 1 then
                valid = false
            end

            if dir == cdir and valid then
                table.insert(result, {unitids, width, word, wtype, dir})
                letters = true
            end
        end
    end

    return result, letters, justletters
end

--[[
This function should only be used in lexical_analysis().
It simply caches the result of codecheck_at() with proper parameters.
]]--
local function codecheck_cache(x, y, dir)
    local ident = tostring(x) .. ";" .. tostring(y) .. ";" .. tostring(dir)
    if _codecheck_cache[ident] == nil then
        _codecheck_cache[ident] = codecheck_at(x, y, dir, true, nil, true, true)
    end
    return _codecheck_cache[ident]
end

--[[
A firstword is any readable unit (text/word/letter) that has no text
preceding it and at least one text in front.
This returns a list if firstwords, each being of the form
{unit_ids, direction, width, word, wordtype}
Width and wordtype aren't used. We still include them here because
they appear in the vanilla function and maybe mods wish to use them.
]]--
local function find_firstwords(checkthese, wordunitresult)
    local firstwords = {}
    local alreadyused = {}

    for _, unit_id in ipairs(checkthese) do
        local unit = mmf.newObject(unit_id)
        local x, y = unit.values[XPOS], unit.values[YPOS]
        local ox, oy, nox, noy = 0, 0
        local tileid = x + y * roomsizex

        setcolour(unit.fixed)

        if alreadyused[tileid] == nil and unit.values[TYPE] ~= texttype.LETTER and unit.flags[DEAD] == false then
            local success = false
            for i=1, 2 do
                -- We now check whether there is no text left/up of this unit...
                if #codecheck_at(x+dirs[i+2][1], y+dirs[i+2][2], i, nil, wordunitresult, false) == 0 then

                    -- ... and at least one text in front.
                    if #codecheck_at(x+dirs[i][1], y+dirs[i][2], i, nil, wordunitresult, true) > 0 then

                        table.insert(firstwords, {{unit_id}, i, 1, unit.strings[UNITNAME], unit.values[TYPE]})

                        if alreadyused[tileid] == nil then
                            alreadyused[tileid] = {}
                        end

                        success = true
                        alreadyused[tileid][i] = 1

                    end
                end
            end
        end
    end

    for a, b in pairs(letterunits_map) do
        for _, data in ipairs(b) do
            local x, y, i = data[3], data[4], data[5]
            local unit_ids = data[7]
            local width = data[6]
            local word, wtype = data[1], data[2]

            local tile_id = x + y * roomsizex

            if alreadyused[tile_id] == nil or alreadyused[tile_id][i] == nil then
                local drs = dirs[i + 2]
                local ndrs = dirs[i]
                local ox = drs[1]
                local oy = drs[2]
                local nox = ndrs[1] * width
                local noy = ndrs[2] * width

                local hm = codecheck_at(x+ox, y+oy, i, nil, nil, false)
                local hm2 = codecheck_at(x+nox, y+noy, i, nil, nil, true)

                if #hm == 0 and #hm2 > 0 then
                    table.insert(firstwords, {unit_ids, i, width, word, wtype})

                    if alreadyused[tile_id] == nil then
                        alreadyused[tile_id] = {}
                    end

                    alreadyused[tile_id][i] = 1
                end
            end
        end
    end

    return firstwords, alreadyused
end

--[[
Here we replace the function calculatesentences().
We do some major modifications to allow custom mechanics and hopefully simplify the process.
Instead of combining all lexing variants into one giant mess, we iteratively create new lexers
that are each responsible for one variant of a sentence. Lexers are able to change position and
direction mid-lexing (this also simplifies letter lexing because one multiletter word teleports
the lexer multiple steps forward).
]]--

--[[
This function is used to keep track of where the lexer has been to detect infinite loops.
Obviously that's impossible without mods that modify parsing direction.
]]--
local function update_lexer_position(lexer)
    if lexer.seen[lexer.dir] == nil then
        lexer.seen[lexer.dir] = {}
    end
    local tile_id = lexer.x + lexer.y * roomsizex
    if lexer.seen[lexer.dir][tile_id] == true then
        HACK_INFINITY = 200
        error("infinity", 0)
    end
    lexer.seen[lexer.dir][tile_id] = true
end

--[[
Unused here but maybe helpful for mods.
]]--
local function get_lexer_text(lexer)
    local multiplicity = 1
    local words = {}
    for _, token in ipairs(lexer.tokens) do
        if #token[1] > 0 then
            table.insert(words, token[1])
        end
        multiplicity = multiplicity * (token.multiplicity or 1)
    end
    local out = table.concat(words, " ")
    if multiplicity > max_multiplicity then
        error("toocomplex", 0)
    end
    if multiplicity > 1 then
        out = out .. " (" .. multiplicity .. "x)"
    end
    return out
end

local function get_unit_parsing_direction(unit)
    --[[
    Unit facing direction is counter-clockwise, starting at 0.
    Parsing direction is clockwise, starting at 1.
    ]]--
    return (-unit.values[DIR] % 4) + 1
end
--[[
This function takes a single lexing step for a given lexer. It may create more lexers.
This corresponds to having multiple variants in a sentence (usually due to text stacking).
]]--
local function lex(lexer, lexers)

    local words, letters, justletters = codecheck_cache(lexer.x, lexer.y, lexer.dir)

    if #words == 0 then
        lexer.done = true
    end

    update_lexer_position(lexer)

    --[[
    If there are multiple words found on the same tile, we split the lexer into one for each word.
    We call this table word_lexers.
    ]]--
    local word_lexers = {lexer}
    for i=2, #words do
        local word_lexer = deepcopy(lexer)
        table.insert(word_lexers, word_lexer)
        table.insert(lexers, word_lexer)
    end

    for i, word in ipairs(words) do
        -- word is of the form {unitids, width, word, wtype, dir, extra, multiplicity}
        -- extra and multiplicity are unused.
        -- We will now proceed by eating exactly one word unit for the chosen lexer.
        local word_lexer = word_lexers[i]
        local lexed = {word[3], word[4], word[1], word[2], multiplicity=1}
        table.insert(word_lexer.tokens, lexed)

        word_lexer.x = word_lexer.x + dirs[word_lexer.dir][1] * word[2]
        word_lexer.y = word_lexer.y + dirs[word_lexer.dir][2] * word[2]
    end
end

--[[
Returns a list of unparsed sentences together with their multiplicity.
]]--
local function lexical_analysis(x, y, dir)
    _codecheck_cache = {}
    local initial_lexer = {
        tokens = {},
        x = x,
        y = y,
        dir = dir,

        seen = {},
        done = false
    }
    local lexers = {initial_lexer}

    while true do

        for _, lexer in ipairs(lexers) do
            if not lexer.done then
                if lex(lexer, lexers) then
                    return {}
                end
                if #lexers > max_lexers then
                    error("toocomplex", 0)
                end
            end
        end

        local all_done = true

        for _, lexer in ipairs(lexers) do
            if not lexer.done then
                all_done = false
                break
            end
        end

        if all_done then
            break
        end
    end

    return lexers
end

-- Sentence is a table of the form {all_ids, common_ids, subjects, verbs, conditions, tags}
local function submit_sentence(sentence)
    -- We first scan through conditions to turn the keep condition into a tag.
    for _, subject in ipairs(sentence[3]) do
        local noun, noun_id = table.unpack(subject)
        for _, verb_properties in ipairs(sentence[4]) do
            local verb, properties = table.unpack(verb_properties)
            for _, prop_id in ipairs(properties) do
                local property, property_id = table.unpack(prop_id)
                local rule = {noun, verb, property}
                local ids = shallowcopy(sentence[2])
                table.insert(ids, noun_id)
                table.insert(ids, property_id)
                addoption(rule, deepcopy(sentence[5]), ids, nil, nil, sentence[6])
            end
        end
    end
end

local function is_equivalent(tb1, tb2)
    if #tb1 ~= #tb2 then
        return false
    end
    for k, v in pairs(tb1) do
        if v ~= tb2[k] then
            return false
        end
    end
    return true
end

local function has_duplicate(sentences, i)
    -- Checks whether sentences[i][1] is the same as sentences[j][1] for j > i.
    -- Note that sentences[i][1] is a list (one per word) of lists (per tile in word) of numbers.
    local ids = sentences[i][1]
    for j=i+1, #sentences do
        local j_ids = sentences[j][1]
        if #ids == #j_ids then
            local equivalent = true
            for k, word_ids in ipairs(ids) do
                if not is_equivalent(word_ids, j_ids[k]) then
                    equivalent = false
                    break
                end
            end
            if equivalent then
                return true
            end
        end
    end
    return false
end

local function remove_duplicates(sentences)
    local out = {}
    for i, sentence in ipairs(sentences) do
        if not has_duplicate(sentences, i) then
            table.insert(out, sentence)
        end
    end
    return out
end

--[[
This function returns a string identifying all rules that mess with parsing.
This is used to detect when a rule formed in this run of code() causes different parser behaviour
and thus require a re-run of code().
]]--
local function make_special_rule_identifier()
    local rule_ids = {}
    for _, rule in ipairs(features) do
        local property = rule[1][3]
        if string.sub(property, 1, 4) == "not " then
            property = string.sub(property, 5)
        end
        if property == "word" then
            local these_rule_ids = {}
            for _, word in ipairs(rule[3]) do
                for _, id in ipairs(word) do
                    table.insert(these_rule_ids, string.format("%.0f", id))
                end
            end
            table.insert(rule_ids, table.concat(these_rule_ids, "-"))
        end
    end
    table.sort(rule_ids)
    return table.concat(rule_ids, ";")
end

local old_rule_identifier

--[[
This function is called several times per turn. It also reruns itself.
1) Initial call in movecommand() with alreadyrun = false
2) Rerun with alreadyrun = true until we get a consistent set of word rules
3) Second call in movecommand(). Here we use the updated read rules and disable new reading.
   This might cause further reruns of code().
4) Several further calls in MF_update().
]]--
local calls_this_turn
function code(alreadyrun)
    if not updatecode then
        return
    end

    _codecheck_cache = {}
    parse_sentence_cache = {}

    --[[
    The function code() is called multiple times per turn, but HACK_INFINITY is not reset in between.
    ]]--
    if HACK_INFINITY == 0 then
        calls_this_turn = 0
        wordunits = {}
        wordrelatedunits = {}
        old_rule_identifier = ""
    end

    if not alreadyrun then
        calls_this_turn = calls_this_turn + 1
    end

    local playrulesound = false
    poweredstatus = {}

    if generaldata.flags[LOGGING] then
        logrulelist.new = {}
    end

    MF_removeblockeffect(0)
    HACK_INFINITY = HACK_INFINITY + 1

    if HACK_INFINITY >= 200 then
        MF_alert("Level destroyed - code() run too many times")
        destroylevel("infinity")
        return
    end

    do_mod_hook("rule_update", {alreadyrun})

    local checkthese = {}
    local wordunitresult = {}

    if #wordunits > 0 then
        for i, v in ipairs(wordunits) do
            if testcond(v[2], v[1]) then
                wordunitresult[v[1]] = 1
                table.insert(checkthese, v[1])
            else
                wordunitresult[v[1]] = 0
            end
        end
    end

    features = {}
    featureindex = {}
    condfeatureindex = {}
    visualfeatures = {}
    notfeatures = {}
    groupfeatures = {}

    do_mod_hook("rule_baserules")

    for i, v in ipairs(baserulelist) do
        addbaserule(v[1], v[2], v[3], v[4])
    end

    formlettermap()

    for _, unit_id in ipairs(codeunits) do
        table.insert(checkthese, unit_id)
    end

    local firstwords, alreadyused = find_firstwords(checkthese, wordunitresult)

    if #checkthese > 0 or #letterunits > 0 then
        local ok, result = pcall(docode, firstwords)

        if not ok then
            if result == "infinity" or result == "toocomplex" then
                destroylevel(result)
                return
            end
            error(result)
        end
        local sentences = remove_duplicates(result)
        for _, sentence in ipairs(sentences) do
            for _=1, sentence.multiplicity do
                submit_sentence(sentence)
            end
        end

        subrules()
        grouprules()
        updatecode = 0

        local _
        wordunits, _, wordrelatedunits = findwordunits()
        local rule_identifier = make_special_rule_identifier()

        if old_rule_identifier ~= rule_identifier then
            old_rule_identifier = rule_identifier
            updatecode = 1
            code(true)
        else
            playrulesound = postrules()
        end
    end

    if not alreadyrun then
        effects_decors()

        if featureindex["broken"] ~= nil then
            brokenblock(checkthese)
        end

        if featureindex["3d"] ~= nil then
            updatevisiontargets()
        end

        if generaldata.flags[LOGGING] then
            updatelogrules()
        end
    end

    do_mod_hook("rule_update_after", {alreadyrun})

    local rulesoundshort = ""
    if playrulesound and generaldata5.values[LEVEL_DISABLERULEEFFECT] == 0 then
        local pmult, sound = checkeffecthistory("rule")
        rulesoundshort = sound
        local rulename = "rule" .. tostring(math.random(1, 5)) .. rulesoundshort
        MF_playsound(rulename)
    end
end

local function get_target_types_verb(tilename)
    if tilename == "is" or tilename == "write" then
        return {texttype.NOUN, texttype.PROPERTY}
    end
    return {texttype.NOUN}
end

local function get_target_types_infix(tilename)
    if tilename == "feeling" then
        return {texttype.PROPERTY}
    end
    return {texttype.NOUN}
end


local function get_sentence_cache_key(sentence)
    local ids = {}
    for _, word in ipairs(sentence) do
        for _, id in ipairs(word[3]) do
            table.insert(ids, string.format("%.0f", id))
        end
        if word[3].emit_lexer then
            table.insert(ids, tostring(word[3].emit_lexer))
        end
    end
    return table.concat(ids, ";")
end
--[[
This function only does syntax analysis.

A sentence is a list of words which are of the form
> {[1] = <name>, [2] = <texttype>, [3] = <list of unitids>, [4] = <width>}
We also add a ["type"] key to opening parentheses and ANDs that are determined while parsing.

I rewrote this function to be a lot stronger than in the base game:
All sentences that parse are expected to actually be valid rules.
Return type is of the form
{all_ids, common_ids, subjects, verbs, conditions, tags}, where
1) all_ids is a list of list of ids (one for each word),
2) common_ids is the same, except the list of ids is empty if the word is not part of every subrule
    (see comment below for more details),
3) subjects is a list of {name, id},
4) verbs is a list of the form {verb, {properties}} and property is of the form {name, id}
5) conditions is a list of the form {name, {targets}}
    (this includes both prefix and infix conditions)
6) tags is a list of string tags
]]--
local function parse_sentence(sentence)
    --[[
    We cache this call based on all unit_ids in the sentence.
    The result is not cached, we only remember that it has been called.
    ]]--
    local key = get_sentence_cache_key(sentence)

    if parse_sentence_cache[key] then
        return {}
    end

    parse_sentence_cache[key] = true

    local state = 0

    local doingnot = false
    local notids = {}
    -- local notwidth = 0
    local notslot = 0

    local subjects = {}
    local conditions = {}
    local verbs = {}
    local tags = {}
    --[[
    maybe_multiplicity is used when parsing non-text-like units that are not yet guaranteed to
    be part of the parsed sentence. We only update multiplicity when it's guaranteed.
    ]]--
    local maybe_multiplicity = 1
    local multiplicity = 1

    local common_ids = {}
    local all_ids = {}
    local targettypes

    local currtiletype = 0
    local prevtiletype = 0

    local prevsafewordid = 0
    local prevsafewordtype = 0

    -- The index of the last finished rule. The corresponding sub-sentence will be returned later.
    local prev_finished

    local reinsert
    -- This lists all steps at which we parsed a text-like unit. Used for reinsertion.

    for step=1, #sentence do

        -- If a word doesn't pass, we don't make progress and stop.
        local progress = true
        local word = sentence[step]

        local tilename = word[1]
        local notname = tilename
        local tiletype = word[2]
        local tileids = shallowcopy(word[3])
        local tilewidth = word[4]

        if string.sub(tilename, 1, 10) == "text_text_" then
            tilename = string.sub(tilename, 6)
        end

        prevtiletype = currtiletype
        currtiletype = tiletype

        if prevtiletype == texttype.NOT then
            doingnot = not doingnot
        end
        if doingnot then
            notname = "not " .. tilename
        end
        if tiletype ~= texttype.NOT then
            doingnot = false
        end

        if tiletype == texttype.VERB then
            targettypes = get_target_types_verb(tilename)
        elseif tiletype == texttype.INFIX then
            targettypes = get_target_types_infix(tilename)
        end

        if prevtiletype == texttype.NOT and (tiletype == texttype.AND or tiletype == texttype.VERB or tiletype == texttype.TAG) then
            progress = false
        elseif tiletype == texttype.NOT then
            if #notids == 0 or prevtiletype == texttype.NOUN then
                notids = tileids
                notslot = step
            end
        elseif (state == 5 or state == 7) and (conditions[#conditions][1] == "facing" or conditions[#conditions][1] == "not facing") and contains({"left", "right", "up", "down"}, tilename) then
            -- This allows the syntax "baba facing up" or "baba facing not up"
            state = 6


        -- Now we work through the DFA
        elseif state == 0 then
            if tiletype == texttype.PREFIX or tiletype == texttype.TAG then
                state = 1
            elseif tiletype == texttype.NOUN then
                state = 3
            else
                progress = false
            end
        elseif state == 1 then
            if tiletype == texttype.AND then
                state = 2
            elseif tiletype == texttype.NOUN then
                state = 3
            else
                progress = false
            end
        elseif state == 2 then
            if tiletype == texttype.PREFIX or tiletype == texttype.TAG then
                state = 1
            else
                progress = false
            end
        elseif state == 3 then
            if tiletype == texttype.AND then
                state = 4
            elseif tiletype == texttype.INFIX then
                state = 5
            elseif tiletype == texttype.VERB then
                state = 8
            else
                progress = false
            end
        elseif state == 4 then
            if tiletype == texttype.NOUN then
                state = 3
            else
                progress = false
            end
        elseif state == 5 then
            if contains(targettypes, tiletype) then
                state = 6
            else
                progress = false
            end
        elseif state == 6 then
            if tiletype == texttype.AND then
                state = 7
            elseif tiletype == texttype.VERB then
                state = 8
            else
                progress = false
            end
        elseif state == 7 then
            if contains(targettypes, tiletype) then
                state = 6
            elseif tiletype == texttype.INFIX then
                state = 5
            else
                progress = false
            end
        elseif state == 8 then
            if contains(targettypes, tiletype) then
                state = 9
            else
                progress = false
            end
        elseif state == 9 then
            if tiletype == texttype.AND then
                state = 10
            else
                progress = false
            end
        elseif state == 10 then
            if contains(targettypes, tiletype) then
                state = 9
            elseif tiletype == texttype.VERB then
                state = 8
            else
                progress = false
            end
        end

        if (progress and tiletype ~= texttype.NOT and tiletype ~= texttype.NOUN) or tiletype == prevtiletype == texttype.NOUN then
            notids = {}
            notslot = 0
        end

        if prevtiletype ~= texttype.NOT and step > 1 then
            prevsafewordid = step-1
            prevsafewordtype = prevtiletype
        end

        if progress then
            if word.multiplicity then
                multiplicity = multiplicity * word.multiplicity * maybe_multiplicity
                maybe_multiplicity = 1
            end

            --[[
            Two things happen here at once:
            1) We keep track of all subrules by saving the tilenames (or notnames) in the
            respective tables.
            2) Once we split the rules into subrules, not every tileid wants to be part of
            every subrule. For instance, in the rule
            > Baba and Keke is You
            the word "Keke" is not part of the "Baba is You" rule and vice versa.

            We set an extra variable that tells us whether this word's ids
            contribute to every subrule.
            ]]--
            local these_ids = tileids
            if tiletype ~= texttype.NOT then
                if tiletype == texttype.PREFIX then
                    table.insert(conditions, {notname, {}})
                elseif state == 3 then
                    -- Subject
                    table.insert(subjects, {notname, tileids})
                    these_ids = {}
                elseif tiletype == texttype.INFIX then
                    table.insert(conditions, {notname, {}})
                elseif state == 6 then
                    -- Infix object
                    table.insert(conditions[#conditions][2], notname)
                elseif tiletype == texttype.VERB then
                    table.insert(verbs, {tilename, {}})
                elseif state == 9 then
                    -- Verb property
                    table.insert(verbs[#verbs][2], {notname, tileids})
                    these_ids = {}
                end
            end

            --[[
            Note that all nots are inserted as common_ids.
            This isn't technically supposed to happen but it seems to simulate the behaviour
            in the base game. Consider the two rules
            > Baba is not not You and Push
            > Baba is not You
            Then "not not You" should be crossed out (because it's not part of any allowed rule)
            but instead we only cross out the "You".
            ]]--
            table.insert(all_ids, tileids)
            table.insert(common_ids, these_ids)
            if tiletype ~= texttype.NOT and state == 9 then
                prev_finished = step
            end

            -- Here we also add tags
            if tiletype == texttype.TAG and not contains(tags, tilename) then
                table.insert(tags, tilename)
            end
        else
            -- If the word goes on, we may want to reinsert the current or next word as a new firstword.
            if step < #sentence then
                if step == 1 and #sentence > 1 then
                    reinsert = 2
                elseif #notids > 0 and notslot > 1 and (tiletype ~= texttype.INFIX or (tiletype == texttype.INFIX and prevtiletype == texttype.NOUN)) and (tiletype ~= texttype.VERB or (tiletype == texttype.VERB and prevtiletype == texttype.NOUN)) then
                    reinsert = notslot
                    --[[
                    #notids > 0 means we stopped after "NOT" or "NOT <noun>"
                    Hence, in the sentence BABA IS NOT KEKE IS YOU,
                    we stop at the second IS and notids will still be populated.
                    Reinsert the "not"
                    ]]--
                elseif prevtiletype == texttype.NOUN and (tiletype == texttype.VERB or tiletype == texttype.INFIX) then
                    -- "BABA IS KEKE IS ..." or "BABA IS KEKE NEAR ...", reinsert KEKE.
                    reinsert = step-1
                elseif prevsafewordtype == texttype.NOUN and prevsafewordid > 0 and prevtiletype == texttype.NOT and tiletype ~= texttype.VERB and tiletype ~= texttype.PROPERTY then
                    -- BABA IS KEKE NOT NOT ... NOT NEAR ...
                    --         ^ prevsafewordid     ^ step
                    reinsert = prevsafewordid
                else
                    reinsert = step
                end
                break
            end
        end
    end

    local parsed_sentences = {}

    if prev_finished ~= nil then
        -- We obtained a parsed sentence. Add it to the output.
        while #all_ids > prev_finished do
            table.remove(common_ids, #common_ids)
            table.remove(all_ids, #all_ids)
        end
        local parsed_sentence = {all_ids, common_ids, subjects, verbs, conditions, tags}
        parsed_sentence.multiplicity = multiplicity
        table.insert(parsed_sentences, parsed_sentence)
    end

    if reinsert ~= nil then
        -- We parse the same sentence starting at the specified step.
        local sub_sentence = {}
        table.move(sentence, reinsert, #sentence, 1, sub_sentence)
        for _, parsed_sentence in ipairs(parse_sentence(sub_sentence)) do
            table.insert(parsed_sentences, parsed_sentence)
        end
    end

    return parsed_sentences

end

local function do_firstword(unitdata, iterations)
    local unitids = unitdata[1]
    local unitid = unitids[1]
    local dir = unitdata[2]
    local word = unitdata[4]

    if string.sub(word, 1, 5) == "text_" then
        word = string.sub(word, 6)
    end

    local unit = mmf.newObject(unitid)
    local x, y = unit.values[XPOS], unit.values[YPOS]

    iterations = iterations + 1

    if iterations > 5000 then
        error("toocomplex", 0)
    end

    local lexers = lexical_analysis(x, y, dir)
    local finals = {}

    for _, lexer in ipairs(lexers) do
        if #lexer.tokens >= 3 then
            for _, parsed_sentence in ipairs(parse_sentence(lexer.tokens)) do
                if parsed_sentence.multiplicity > max_multiplicity then
                    error("toocomplex", 0)
                end
                table.insert(finals, parsed_sentence)
            end
        end
    end

    return iterations, finals
end

function docode(firstwords)
    local iterations = 0

    if not firstwords or #firstwords == 0 then
        return {}
    end

    local all_sentences = {}
    local success, sentences
    for k, unitdata in ipairs(firstwords) do
        iterations, sentences = do_firstword(unitdata, iterations)
        for _, sentence in ipairs(sentences) do
            table.insert(all_sentences, sentence)
        end
    end
    return all_sentences
end
