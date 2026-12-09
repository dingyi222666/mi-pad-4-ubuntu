dofile(assert(os.getenv("CLOVER_HYPRYOU_MAIN")))
hl.config({
    ecosystem = { no_donation_nag = true, no_update_news = true },
    misc = { key_press_enables_dpms = false, mouse_move_enables_dpms = false },
    cursor = { hide_on_touch = false, hide_on_key_press = false, inactive_timeout = 0, no_hardware_cursors = 1 },
})
if hl.unbind then
    hl.unbind("XF86PowerOff")
end
hl.bind("XF86PowerOff", hl.dsp.dpms({ action = "toggle", monitor = "DSI-1" }), { locked = true })
