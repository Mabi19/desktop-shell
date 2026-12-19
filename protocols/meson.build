fs = import('fs')

wl_vapi_gen = find_program('wl-vapi-gen', required: true)
wayland_scanner = find_program('wayland-scanner', required: true)

protocols = [
    'hyprland-focus-grab-v1.xml',
]

protocol_deps = []

foreach protocol : protocols
    base_name = fs.stem(protocol)
    header_name = base_name + '.h'

    client_header = custom_target(
        fs.name(protocol) + '_header',
        input: protocol,
        output: header_name,
        command: [
            wayland_scanner,
            '-c', 'client-header',
            '@INPUT@',
            '@OUTPUT@',
        ],
    )

    code = custom_target(
        fs.name(protocol) + '_code',
        input: protocol,
        output: base_name + '.c',
        command: [
            wayland_scanner,
            '-c', 'private-code',
            '@INPUT@',
            '@OUTPUT@',
        ],
    )

    vapi = custom_target(
        fs.name(protocol) + '_vapi',
        input: [protocol, client_header],
        output: base_name + '.vapi',
        command: [
            wl_vapi_gen,
            '--vapi', '@OUTPUT@',
            '--protocol', '@INPUT0@',
            '--cheader', header_name,
        ],
    )

    protocol_deps += declare_dependency(
        dependencies: [wl_dep],
        include_directories: include_directories('.'),
        sources: [client_header, code, vapi],
    )
endforeach
