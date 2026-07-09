--------------------------------------------------
-- Quick Notes
-- Hammerspoon
--------------------------------------------------

local HOME = os.getenv("HOME")
local TODAY_FILE = HOME .. "/Documents/today.md"
local hasTask, task = pcall(require, "hs.task")
if not hasTask then task = nil end
local hasDialog, dialog = pcall(require, "hs.dialog")
if not hasDialog then dialog = nil end

local AUTO_CLOSE_TIME = 2
local HOVER_CHECK_INTERVAL = 0.1
local NOTES_REFRESH_INTERVAL = 20
local NOTES_READ_TIMEOUT = 8
local WRITE_TIMEOUT = 8
local CURRENT_SOURCE = "notes" -- "notes" or "today"
local NOTE_TITLE_KEYWORD = "未来" -- 标题包含这个关键词即可，比如“未来两周的安排”
local hoverHoldEnabled = true
local inputPromptActive = false

local canvas = nil
local visible = false
local closeTimer = nil
local hoverTimer = nil
local watcher = nil
local escWatcher = nil
local width = 680
local height = 460
local notesCache = "正在读取备忘录..."
local notesLoading = false
local notesTask = nil
local notesTimeout = nil
local notesScriptPath = nil
local writeTask = nil
local writeTimeout = nil
local notesRequestID = 0
local notesLastRefreshAt = 0
local notesHasGoodContent = false
local refresh = nil
local resetCloseTimer = nil
local fadeTimer = nil
local hideNotes = nil

--------------------------------------------------
-- Apple Notes
--------------------------------------------------

local function shellQuote(value)
    return "'" .. tostring(value):gsub("'", "'\\''") .. "'"
end

local function htmlEscape(value)
    return tostring(value or "")
        :gsub("&", "&amp;")
        :gsub("<", "&lt;")
        :gsub(">", "&gt;")
        :gsub('"', "&quot;")
        :gsub("'", "&#39;")
        :gsub("\r\n", "\n")
        :gsub("\r", "\n")
        :gsub("\n", "<br>")
end

local function appendBlock(text)
    local stamp = os.date("%Y-%m-%d %H:%M")
    return "- " .. stamp .. " " .. tostring(text or "") .. "\n"
end

local function notesScript()
    return string.format([[
function clean(html) {
    return String(html || "")
        .replace(/<br\s*\/?>/gi, "\n")
        .replace(/<\/(div|p|li|h1|h2|h3|h4|h5|h6)>/gi, "\n")
        .replace(/<[^>]+>/g, " ")
        .replace(/&nbsp;/g, " ")
        .replace(/&amp;/g, "&")
        .replace(/&lt;/g, "<")
        .replace(/&gt;/g, ">")
        .replace(/&quot;/g, "\"")
        .replace(/&#39;/g, "'")
        .replace(/[ \t]+/g, " ")
        .replace(/\n\s+/g, "\n")
        .replace(/\n{3,}/g, "\n\n")
        .trim();
}

const keyword = %q;
const Notes = Application("com.apple.Notes");
const notes = Notes.notes();
let selected = null;

for (let i = 0; i < notes.length; i++) {
    try {
        const note = notes[i];
        const title = String(note.name());
        if (keyword && title.indexOf(keyword) === -1) continue;

        const modifiedDate = note.modificationDate();
        const modified = modifiedDate ? modifiedDate.getTime() : 0;

        if (!selected || modified > selected.modified) {
            selected = { note, title, modified };
        }
    } catch (err) {}
}

if (!selected) {
    "没有找到标题包含“" + keyword + "”的备忘录";
} else {
    let body = clean(String(selected.note.body() || ""));
    if (body.indexOf(selected.title) === 0) {
        body = body.slice(selected.title.length).trim();
    }
    "【" + selected.title + "】\n" + body.slice(0, 1400);
}
]], NOTE_TITLE_KEYWORD)
end

local function appendNotesScript(text)
    local htmlLine = "<div>" .. htmlEscape(appendBlock(text)):gsub("<br>$", "") .. "</div>"

    return string.format([[
const keyword = %q;
const addition = %q;
const Notes = Application("com.apple.Notes");
const notes = Notes.notes();
let selected = null;

for (let i = 0; i < notes.length; i++) {
    try {
        const note = notes[i];
        const title = String(note.name());
        if (keyword && title.indexOf(keyword) === -1) continue;

        const modifiedDate = note.modificationDate();
        const modified = modifiedDate ? modifiedDate.getTime() : 0;

        if (!selected || modified > selected.modified) {
            selected = { note, title, modified };
        }
    } catch (err) {}
}

if (!selected) {
    throw new Error("没有找到标题包含“" + keyword + "”的备忘录");
}

const current = String(selected.note.body() || "");
selected.note.body = current + "\n" + addition;
"OK";
]], NOTE_TITLE_KEYWORD, htmlLine)
end

local function removeTempFile(path)
    if path and path ~= "" then
        pcall(os.remove, path)
    end
end

local function stopNotesTimeout()
    if notesTimeout then
        notesTimeout:stop()
        notesTimeout = nil
    end
end

local function finishNotesRequest(requestID, scriptPath)
    removeTempFile(scriptPath)

    if notesScriptPath == scriptPath then
        notesScriptPath = nil
    end

    if requestID ~= notesRequestID then
        return false
    end

    stopNotesTimeout()
    notesTask = nil
    notesLoading = false
    return true
end

local function cancelNotesRead()
    notesRequestID = notesRequestID + 1
    notesLoading = false
    stopNotesTimeout()

    if notesTask then
        pcall(function() notesTask:terminate() end)
        notesTask = nil
    end

    if notesScriptPath then
        removeTempFile(notesScriptPath)
        notesScriptPath = nil
    end
end

local function setNotesError(message)
    notesHasGoodContent = false
    notesCache = message .. "\n\n如果是权限问题：系统设置 > 隐私与安全性 > 自动化，允许 Hammerspoon 控制“备忘录”。"
end

local function runJavaScript(script, callback)
    if writeTimeout then
        writeTimeout:stop()
        writeTimeout = nil
    end

    if writeTask then
        pcall(function() writeTask:terminate() end)
        writeTask = nil
    end

    local scriptPath = os.tmpname() .. ".js"
    local file = io.open(scriptPath, "w")

    if not file then
        callback(false, "无法创建临时脚本文件")
        return
    end

    file:write(script)
    file:close()

    if not task then
        local command = "/usr/bin/osascript -l JavaScript " .. shellQuote(scriptPath) .. " 2>&1"
        local output, ok = hs.execute(command, true)
        removeTempFile(scriptPath)
        callback(ok, tostring(output))
        return
    end

    local completed = false
    writeTask = task.new("/usr/bin/osascript", function(exitCode, stdOut, stdErr)
        if completed then return end
        completed = true

        if writeTimeout then
            writeTimeout:stop()
            writeTimeout = nil
        end

        writeTask = nil
        removeTempFile(scriptPath)

        if exitCode == 0 then
            callback(true, stdOut or "")
        else
            callback(false, (stdErr and stdErr ~= "") and stdErr or tostring(stdOut))
        end
    end, { "-l", "JavaScript", scriptPath })

    if writeTask and writeTask:start() then
        writeTimeout = hs.timer.doAfter(WRITE_TIMEOUT, function()
            if completed then return end
            completed = true

            if writeTask then
                pcall(function() writeTask:terminate() end)
                writeTask = nil
            end

            removeTempFile(scriptPath)
            callback(false, "写入超时，请稍后再试")
        end)

        return
    end

    removeTempFile(scriptPath)
    writeTask = nil
    callback(false, "无法启动 osascript")
end

local function updateNotesAsync(force)
    if notesLoading then return end

    local now = hs.timer.secondsSinceEpoch()
    if not force and notesHasGoodContent and now - notesLastRefreshAt < NOTES_REFRESH_INTERVAL then
        return
    end

    notesRequestID = notesRequestID + 1
    local requestID = notesRequestID
    notesLoading = true
    stopNotesTimeout()

    if not notesHasGoodContent then
        notesCache = "正在读取备忘录..."
    end

    local scriptPath = os.tmpname() .. ".js"
    local file = io.open(scriptPath, "w")

    if not file then
        notesLoading = false
        setNotesError("无法创建临时脚本文件")
        return
    end

    file:write(notesScript())
    file:close()
    notesScriptPath = scriptPath

    if not task then
        local command = "/usr/bin/osascript -l JavaScript " .. shellQuote(scriptPath) .. " 2>&1"
        local output, ok = hs.execute(command, true)

        if not finishNotesRequest(requestID, scriptPath) then
            return
        end

        if ok then
            notesCache = tostring(output):gsub("%s+$", "")
            notesHasGoodContent = true
            notesLastRefreshAt = hs.timer.secondsSinceEpoch()
        else
            setNotesError("无法读取备忘录\n\n" .. tostring(output))
        end

        return
    end

    notesTask = task.new("/usr/bin/osascript", function(exitCode, stdOut, stdErr)
        if not finishNotesRequest(requestID, scriptPath) then
            return
        end

        if exitCode == 0 and stdOut and stdOut:gsub("%s+", "") ~= "" then
            notesCache = stdOut:gsub("%s+$", "")
            notesHasGoodContent = true
            notesLastRefreshAt = hs.timer.secondsSinceEpoch()
        else
            local message = (stdErr and stdErr ~= "") and stdErr or stdOut
            setNotesError("无法读取备忘录\n\n" .. tostring(message))
        end

        if visible and CURRENT_SOURCE == "notes" then
            refresh()
            resetCloseTimer()
        end
    end, { "-l", "JavaScript", scriptPath })

    if notesTask then
        local started = notesTask:start()
        if not started then
            finishNotesRequest(requestID, scriptPath)
            setNotesError("无法启动 osascript")
            return
        end

        notesTimeout = hs.timer.doAfter(NOTES_READ_TIMEOUT, function()
            if notesLoading and requestID == notesRequestID then
                notesRequestID = notesRequestID + 1
                notesLoading = false
                notesTimeout = nil
                setNotesError("读取备忘录超时，请稍后再试")

                if notesTask then
                    pcall(function() notesTask:terminate() end)
                    notesTask = nil
                end

                removeTempFile(scriptPath)
                if notesScriptPath == scriptPath then
                    notesScriptPath = nil
                end

                if visible and CURRENT_SOURCE == "notes" then
                    refresh()
                    resetCloseTimer()
                end
            end
        end)
    else
        finishNotesRequest(requestID, scriptPath)
        setNotesError("无法启动 osascript")
    end
end

local function readAppleNotes()
    return notesCache
end

--------------------------------------------------
-- today.md
--------------------------------------------------

local function readToday()
    local file = io.open(TODAY_FILE, "r")

    if not file then
        return "today.md 不存在\n\n" .. TODAY_FILE
    end

    local content = file:read("*a")
    file:close()

    if content:gsub("%s+", "") == "" then
        return "today.md 是空的"
    end

    return content
end

local function appendToday(text)
    local file = io.open(TODAY_FILE, "a")

    if not file then
        return false, "无法写入 today.md\n\n" .. TODAY_FILE
    end

    file:write("\n" .. appendBlock(text))
    file:close()
    return true
end

local function appendAppleNotes(text, callback)
    cancelNotesRead()

    runJavaScript(appendNotesScript(text), function(ok, output)
        if ok then
            notesHasGoodContent = false
            updateNotesAsync(true)
            callback(true)
        else
            callback(false, "无法写入备忘录\n\n" .. tostring(output))
        end
    end)
end

local function appendCurrentSource(text)
    local content = tostring(text or ""):gsub("^%s+", ""):gsub("%s+$", "")

    if content == "" then
        hs.alert.show("没有输入内容")
        return
    end

    if CURRENT_SOURCE == "today" then
        local ok, message = appendToday(content)

        if ok then
            refresh()
            resetCloseTimer()
            hs.alert.show("已写入 today.md")
        else
            hs.alert.show(message)
        end

        return
    end

    appendAppleNotes(content, function(ok, message)
        if ok then
            hs.alert.show("已写入备忘录")
        else
            hs.alert.show(message)
        end
    end)
end

local function readContent()
    if CURRENT_SOURCE == "today" then
        return readToday()
    end

    return readAppleNotes()
end

local function sourceTitle()
    if CURRENT_SOURCE == "today" then
        return "📄 today.md"
    end

    return "📝 Apple Notes"
end

--------------------------------------------------
-- 创建窗口
--------------------------------------------------

local function panelFrame()
    local screen = hs.mouse.getCurrentScreen() or hs.screen.mainScreen()
    local screenFrame = screen:frame()

    return {
        x = screenFrame.x + (screenFrame.w - width) / 2,
        y = screenFrame.y + (screenFrame.h - height) / 2,
        w = width,
        h = height
    }
end

local function centerWindow()
    if canvas then
        canvas:frame(panelFrame())
    end
end

local function isMouseInsidePanel()
    if not canvas then return false end

    local frame = canvas:frame()
    local point = hs.mouse.absolutePosition()

    return point.x >= frame.x
        and point.x <= frame.x + frame.w
        and point.y >= frame.y
        and point.y <= frame.y + frame.h
end

local function createWindow()
    canvas = hs.canvas.new(panelFrame())

    canvas:behavior(hs.canvas.windowBehaviors.canJoinAllSpaces)
    canvas:level(hs.canvas.windowLevels.floating)
    canvas:alpha(0)

    canvas:appendElements({
        {
            id = "shadow",
            type = "rectangle",
            action = "fill",
            frame = { x = 10, y = 12, w = width - 20, h = height - 20 },
            roundedRectRadii = { xRadius = 22, yRadius = 22 },
            fillColor = { white = 0, alpha = 0.28 }
        },
        {
            id = "background",
            type = "rectangle",
            action = "fill",
            frame = { x = 0, y = 0, w = width - 20, h = height - 22 },
            roundedRectRadii = { xRadius = 22, yRadius = 22 },
            fillColor = { red = 0.07, green = 0.075, blue = 0.085, alpha = 0.88 },
            strokeColor = { white = 1, alpha = 0.12 },
            strokeWidth = 1
        },
        {
            id = "title",
            type = "text",
            text = "",
            textSize = 24,
            textFont = ".AppleSystemUIFontBold",
            frame = { x = 30, y = 24, w = 300, h = 34 },
            textColor = { white = 1, alpha = 0.95 }
        },
        {
            id = "hint",
            type = "text",
            text = "",
            textSize = 12,
            frame = { x = 330, y = 30, w = 310, h = 24 },
            textAlignment = "right",
            textColor = { white = 1, alpha = 0.46 }
        },
        {
            id = "divider",
            type = "rectangle",
            action = "fill",
            frame = { x = 30, y = 72, w = 600, h = 1 },
            fillColor = { white = 1, alpha = 0.12 }
        },
        {
            id = "content",
            type = "text",
            text = "",
            textSize = 17,
            frame = { x = 30, y = 92, w = 600, h = 330 },
            textColor = { white = 1, alpha = 0.92 }
        }
    })
end

--------------------------------------------------
-- 更新内容
--------------------------------------------------

refresh = function()
    if not canvas then return end

    canvas["title"].text = sourceTitle()
    canvas["hint"].text = hoverHoldEnabled and "⌥⌘A Add  ⌥⌘H Hold" or "⌥⌘A Add  ⌥⌘H Auto"
    canvas["content"].text = readContent()
end

--------------------------------------------------
-- 显示 / 隐藏
--------------------------------------------------

resetCloseTimer = function()
    if closeTimer then
        closeTimer:stop()
        closeTimer = nil
    end

    if inputPromptActive then
        return
    end

    if hoverHoldEnabled and visible and isMouseInsidePanel() then
        return
    end

    closeTimer = hs.timer.doAfter(AUTO_CLOSE_TIME, function()
        if visible then
            hideNotes()
        end
    end)
end

local function stopHoverTimer()
    if hoverTimer then
        hoverTimer:stop()
        hoverTimer = nil
    end
end

local function startHoverTimer()
    stopHoverTimer()

    if not hoverHoldEnabled then return end

    hoverTimer = hs.timer.doEvery(HOVER_CHECK_INTERVAL, function()
        if not visible then
            stopHoverTimer()
            return
        end

        if isMouseInsidePanel() then
            if closeTimer then
                closeTimer:stop()
                closeTimer = nil
            end
        elseif not closeTimer then
            resetCloseTimer()
        end
    end)
end

function showNotes(forceNotesRefresh)
    if not canvas then
        createWindow()
    end

    centerWindow()

    if CURRENT_SOURCE == "notes" then
        updateNotesAsync(forceNotesRefresh)
    end

    refresh()

    canvas:alpha(0)
    canvas:show()
    visible = true

    local alpha = 0
    if fadeTimer then
        fadeTimer:stop()
    end

    fadeTimer = hs.timer.doEvery(0.02, function()
        alpha = alpha + 0.12
        canvas:alpha(math.min(alpha, 1))

        if alpha >= 1 then
            fadeTimer:stop()
        end
    end)

    resetCloseTimer()
    startHoverTimer()
end

hideNotes = function()
    if closeTimer then
        closeTimer:stop()
        closeTimer = nil
    end

    if fadeTimer then
        fadeTimer:stop()
        fadeTimer = nil
    end

    stopHoverTimer()

    if canvas then
        canvas:hide()
    end

    visible = false
end

local function toggleNotes()
    if visible then
        hideNotes()
    else
        showNotes()
    end
end

local function switchSource(source)
    CURRENT_SOURCE = source
    showNotes(source == "notes")
end

local function toggleHoverHold()
    hoverHoldEnabled = not hoverHoldEnabled

    if visible then
        refresh()

        if hoverHoldEnabled then
            startHoverTimer()
            resetCloseTimer()
        else
            stopHoverTimer()
            resetCloseTimer()
        end
    end

    hs.alert.show(hoverHoldEnabled and "Hover Hold On" or "Hover Hold Off")
end

local function promptAppendContent()
    if not dialog or not dialog.textPrompt then
        hs.alert.show("当前 Hammerspoon 不支持输入框")
        return
    end

    inputPromptActive = true
    if closeTimer then
        closeTimer:stop()
        closeTimer = nil
    end

    if not visible then
        showNotes()
    else
        refresh()
    end

    local target = CURRENT_SOURCE == "today" and "today.md" or "Apple Notes"
    local button, text = dialog.textPrompt(
        "写入 " .. target,
        "输入内容，按 Enter 添加到当前展示源。",
        "",
        "添加",
        "取消"
    )

    inputPromptActive = false

    if button == "添加" then
        appendCurrentSource(text)
    end

    resetCloseTimer()
end

--------------------------------------------------
-- 快捷键
--------------------------------------------------

hs.hotkey.bind({ "alt", "cmd" }, "N", toggleNotes)
hs.hotkey.bind({ "alt", "cmd" }, "1", function() switchSource("notes") end)
hs.hotkey.bind({ "alt", "cmd" }, "2", function() switchSource("today") end)
hs.hotkey.bind({ "alt", "cmd" }, "H", toggleHoverHold)
hs.hotkey.bind({ "alt", "cmd" }, "A", promptAppendContent)

--------------------------------------------------
-- ESC 关闭
--------------------------------------------------

escWatcher = hs.eventtap.new({ hs.eventtap.event.types.keyDown }, function(event)
    if inputPromptActive then
        return false
    end

    if visible then
        local key = hs.keycodes.map[event:getKeyCode()]

        if key == "escape" or event:getKeyCode() == 53 then
            hideNotes()
            return true
        end
    end

    return false
end)

escWatcher:start()

--------------------------------------------------
-- 文件监听
--------------------------------------------------

watcher = hs.pathwatcher.new(HOME .. "/Documents", function(paths)
    if not visible or CURRENT_SOURCE ~= "today" then return end

    for _, path in ipairs(paths or {}) do
        if path == TODAY_FILE or path:match("/today%.md$") then
            refresh()
            resetCloseTimer()
            break
        end
    end
end)

watcher:start()

--------------------------------------------------
-- 初始化
--------------------------------------------------

createWindow()
hs.timer.doAfter(0.5, function()
    updateNotesAsync(true)
end)
hs.alert.show("Quick Notes Loaded")
