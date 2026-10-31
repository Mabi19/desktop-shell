hl.layer_rule({
    name = "blur-osd",
    match = {
        namespace = "osd"
    },
    blur = true,
    ignore_alpha = 0.5,
})
