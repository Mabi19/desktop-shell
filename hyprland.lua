hl.layer_rule({
    name = "blur-osd",
    match = {
        namespace = "osd"
    },
    blur = true,
    ignore_alpha = 0.5,
})

---@param action "show"|"hide"|"toggle"
---@param monitor? HL.Monitor
local function side_panel(action, monitor)
    local target_monitor = monitor or hl.get_active_monitor()
    if target_monitor == nil then
        return
    end

    hl.exec_cmd(("mabictl side-panel %s %s"):format(action, target_monitor.name))
end

return {
    bar = {
        ---@param above_fullscreen boolean
        set_above_fullscreen = function(above_fullscreen)
            local action = above_fullscreen and "show" or "hide"
            hl.exec_cmd("mabictl bar-above-fullscreen " .. action)
        end,
    },
    side_panel = {
        ---@param monitor? HL.Monitor
        show = function(monitor)
            side_panel("show", monitor)
        end,
        ---@param monitor? HL.Monitor
        hide = function(monitor)
            side_panel("hide", monitor)
        end,
        ---@param monitor? HL.Monitor
        toggle = function(monitor)
            side_panel("toggle", monitor)
        end,
    },
}
