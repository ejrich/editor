#if os == OS.Linux {
    enum LinuxWindowBackend {
        X11;
        Wayland;
    }

    linux_window_backend: LinuxWindowBackend;

    struct Window {
        handle: void*;
        window: u64;
        graphics_context: void*;
        wl_display: wl_display*;
        wl_surface: wl_surface*;
    }
}
else {
    struct Window {
        handle: void*;
        window: u64;
        graphics_context: void*;
    }
}

window: Window;

display_width: u32;
display_height: u32;

init_display() {
    #if os == OS.Linux {
        window_update_pipes: Array<int>[2];
        pipe(window_update_pipes.data);
        window_update_read_pipe = window_update_pipes[0];
        window_update_write_pipe = window_update_pipes[1];

        wayland_display := wl_display_connect(null);
        if wayland_display {
            linux_window_backend = LinuxWindowBackend.Wayland;
            window.wl_display = wayland_display;
            window.handle = wayland_display;
            init_wayland_display();
        }
        else {
            linux_window_backend = LinuxWindowBackend.X11;
            init_x11_display();
        }
    }
    else #if os == OS.Windows {
        init_win32_display();
    }
}

create_window() {
    #if os == OS.Linux {
        if linux_window_backend == LinuxWindowBackend.Wayland {
            create_wayland_window();
            log("Opened Wayland window of size %x% with handle %\n", settings.window_width, settings.window_height, window.handle);
        }
        else {
            create_x11_window();
            log("Opened X11 window of size %x% with handle %\n", settings.window_width, settings.window_height, window.handle);
        }
    }
    else #if os == OS.Windows {
        create_win32_window();
        log("Opened window of size %x% with handle %\n", settings.window_width, settings.window_height, window.handle);
    }
}

close_window() {
    #if os == OS.Linux {
        if linux_window_backend == LinuxWindowBackend.Wayland {
            close_wayland_window();
            log("Wayland window % closed\n", window.handle);
        }
        else {
            close_x11_window();
            log("X11 window % closed\n", window.handle);
        }
    }
    else #if os == OS.Windows {
        close_win32_window();
        log("Window % closed\n", window.handle);
    }
}

show_window() {
    #if os == OS.Windows {
        ShowWindow(window.handle, WindowShow.SW_NORMAL);
    }
}

// Poll new events from the window and dispatch the necessary event handlers
handle_inputs() {
    #if os == OS.Linux {
        if linux_window_backend == LinuxWindowBackend.Wayland {
            handle_wayland_inputs();
        }
        else {
            handle_x11_inputs();
        }
    }
    else #if os == OS.Windows {
        handle_win32_inputs();
    }
}

trigger_window_update() {
    #if os == OS.Linux {
        ping: u8 = 1;
        write(window_update_write_pipe, &ping, 1);
    }
    #if os == OS.Windows {
        PostMessageW(window.handle, MessageType.WM_USER, 0, 0);
    }
}

float, float get_cursor_position() {
    #if os == OS.Linux {
        if linux_window_backend == LinuxWindowBackend.Wayland {
            return get_wayland_cursor_position();
        }
        else {
            return get_x11_cursor_position();
        }
    }
    else #if os == OS.Windows {
        return get_win32_cursor_position();
    }
}

#if os == OS.Linux {
    CLIPBOARD: s64;

    set_wayland_clipboard_selection() {
        if wayland_data_device_manager == null || wayland_data_device == null || wayland_last_input_serial == 0 return;

        if wayland_data_source {
            wl_data_source_destroy(wayland_data_source);
            wayland_data_source = null;
        }

        wayland_data_source = wl_data_device_manager_create_data_source(wayland_data_device_manager);
        if wayland_data_source == null return;

        wl_data_source_add_listener(wayland_data_source, &wayland_data_source_listener, null);
        utf8_mime := "text/plain;charset=utf-8"; #const
        utf8_string_mime := "UTF8_STRING"; #const
        plain_mime := "text/plain"; #const
        wl_data_source_offer(wayland_data_source, utf8_mime.data);
        wl_data_source_offer(wayland_data_source, utf8_string_mime.data);
        wl_data_source_offer(wayland_data_source, plain_mime.data);

        wayland_owns_selection = true;
        wl_data_device_set_selection(wayland_data_device, wayland_data_source, wayland_last_input_serial);
        wl_display_flush(window.wl_display);
    }

    init_wayland_clipboard() {
        if wayland_selection_offer != null && wayland_selection_mime.length > 0 && !wayland_owns_selection {
            request_wayland_clipboard_read(wayland_selection_offer, wayland_selection_mime);
        }
    }
}

#private

// ==================== Shared ====================

resize_window(u32 width, u32 height) {
    settings = { window_width = width; window_height = height; }
    handle_window_resize();
}

float, float convert_coordinates(int x, int y) {
    width_scale := cast(float, settings.window_width / 2);
    x_pos := (x - width_scale) / width_scale;

    height_scale := cast(float, settings.window_height / 2);
    y_pos := (height_scale - y) / height_scale;

    return x_pos, y_pos;
}

KeyCode, ModCode select_keycode(KeyCode code, KeyCode shifted_code, ModCode mod_code) {
    if mod_code & ModCode.Shift
        return shifted_code, mod_code & (ModCode.Alt | ModCode.Control);

    return code, mod_code;
}

#if os == OS.Linux {
    #import X11
    #import wayland
    #import xkbcommon

    // ==================== Linux Shared ====================

    window_update_read_pipe: int;
    window_update_write_pipe: int;
    fd_listen_count: int;

    struct BitmapHeader {
        magic: u16;
        size1: u16;
        size2: u16;
        reserved0: u16;
        reserved1: u16;
        offset1: u16;
        offset2: u16;
        header1: u16;
        header2: u16;
        width1: u16;
        width2: u16;
        height1: u16;
        height2: u16;
    }

    KeyCode, ModCode convert_codes(u64 keysym, ModCode mod_code) {
        if (keysym & 0xFF00) == 0 {
            if keysym >= 'a' && keysym <= 'z'
                return cast(KeyCode, keysym), mod_code;

            if keysym >= '0' && keysym <= '9' {
                if mod_code & ModCode.Shift {
                    mod_code &= ModCode.Alt | ModCode.Control;
                    switch keysym {
                        case '0'; keysym = ')';
                        case '1'; keysym = '!';
                        case '2'; keysym = '@';
                        case '3'; keysym = '#';
                        case '4'; keysym = '$';
                        case '5'; keysym = '%';
                        case '6'; keysym = '^';
                        case '7'; keysym = '&';
                        case '8'; keysym = '*';
                        case '9'; keysym = '(';
                    }
                }
                return cast(KeyCode, keysym), mod_code;
            }

            switch keysym {
                case ';';  return select_keycode(KeyCode.Semicolon, KeyCode.Colon, mod_code);
                case '=';  return select_keycode(KeyCode.Equals, KeyCode.Plus, mod_code);
                case ',';  return select_keycode(KeyCode.Comma, KeyCode.LessThan, mod_code);
                case '-';  return select_keycode(KeyCode.Minus, KeyCode.Underscore, mod_code);
                case '.';  return select_keycode(KeyCode.Period, KeyCode.GreaterThan, mod_code);
                case '/';  return select_keycode(KeyCode.ForwardSlash, KeyCode.Question, mod_code);
                case '`';  return select_keycode(KeyCode.Tick, KeyCode.Tilde, mod_code);
                case '[';  return select_keycode(KeyCode.OpenBracket, KeyCode.OpenBrace, mod_code);
                case '\\'; return select_keycode(KeyCode.BackSlash, KeyCode.Pipe, mod_code);
                case ']';  return select_keycode(KeyCode.CloseBracket, KeyCode.CloseBrace, mod_code);
                case '\''; return select_keycode(KeyCode.Apostrophe, KeyCode.Quotation, mod_code);
            }

            return cast(KeyCode, keysym), mod_code;
        }

        if keysym >= XK_F1 && keysym <= XK_F12 return cast(KeyCode, keysym - 0xFEBE), mod_code;

        switch keysym {
            case XK_BackSpace; return KeyCode.Backspace, mod_code;
            case XK_Tab;       return KeyCode.Tab, mod_code;
            case XK_Return;    return KeyCode.Enter, mod_code;
            case XK_Escape;    return KeyCode.Escape, mod_code;
            case XK_Left;      return KeyCode.Left, mod_code;
            case XK_Up;        return KeyCode.Up, mod_code;
            case XK_Right;     return KeyCode.Right, mod_code;
            case XK_Down;      return KeyCode.Down, mod_code;
            case XK_Shift_L;
            case XK_Shift_R;   return KeyCode.Shift, mod_code;
            case XK_Control_L;
            case XK_Control_R; return KeyCode.Control, mod_code;
            case XK_Alt_L;
            case XK_Alt_R;     return KeyCode.Alt, mod_code;
            case XK_Delete;    return KeyCode.Delete, mod_code;
        }

        return KeyCode.Unhandled, mod_code;
    }

    // ==================== Wayland ====================

    wayland_registry: wl_registry*;
    wayland_compositor: wl_compositor*;
    wayland_shm: wl_shm*;
    wayland_xdg_wm_base: xdg_wm_base*;
    wayland_xdg_surface: xdg_surface*;
    wayland_xdg_toplevel: xdg_toplevel*;
    wayland_decoration_manager: zxdg_decoration_manager_v1*;
    wayland_toplevel_decoration: zxdg_toplevel_decoration_v1*;
    wayland_icon_manager: xdg_toplevel_icon_manager_v1*;
    wayland_toplevel_icon: xdg_toplevel_icon_v1*;
    wayland_icon_buffer: wl_buffer*;
    wayland_cursor_surface: wl_surface*;
    wayland_cursor_buffer: wl_buffer*;
    wayland_seat: wl_seat*;
    wayland_keyboard: wl_keyboard*;
    wayland_pointer: wl_pointer*;
    wayland_output: wl_output*;
    wayland_data_device_manager: wl_data_device_manager*;
    wayland_data_device: wl_data_device*;
    wayland_data_source: wl_data_source*;
    wayland_pending_offer: wl_data_offer*;
    wayland_selection_offer: wl_data_offer*;

    wayland_xkb_context: xkb_context*;
    wayland_xkb_keymap: xkb_keymap*;
    wayland_xkb_state: xkb_state*;

    wayland_fd: int;
    wayland_configured := false;
    wayland_pending_width: s32;
    wayland_pending_height: s32;
    wayland_pointer_x: float64;
    wayland_pointer_y: float64;
    wayland_scroll_x: float64;
    wayland_scroll_y: float64;
    wayland_current_mod_code: ModCode;
    wayland_last_input_serial: u32;

    wayland_repeat_rate: s32 = 25;
    wayland_repeat_delay: s32 = 600;
    wayland_repeat_active := false;
    wayland_repeat_keycode: u32;
    wayland_repeat_next_time: u64;

    wayland_owns_selection := false;
    wayland_pending_offer_mime: string;
    wayland_selection_mime: string;

    wayland_clipboard_lock: u32;
    wayland_pending_clipboard: string;
    wayland_has_pending_clipboard := false;

    wayland_registry_listener: wl_registry_listener;
    wayland_xdg_wm_base_listener: xdg_wm_base_listener;
    wayland_xdg_surface_listener: xdg_surface_listener;
    wayland_xdg_toplevel_listener: xdg_toplevel_listener;
    wayland_seat_listener: wl_seat_listener;
    wayland_keyboard_listener: wl_keyboard_listener;
    wayland_pointer_listener: wl_pointer_listener;
    wayland_output_listener: wl_output_listener;
    wayland_data_device_listener: wl_data_device_listener;
    wayland_data_source_listener: wl_data_source_listener;
    wayland_data_offer_listener: wl_data_offer_listener;

    LINUX_BTN_LEFT: u32   = 0x110; #const
    LINUX_BTN_RIGHT: u32  = 0x111; #const
    LINUX_BTN_MIDDLE: u32 = 0x112; #const
    LINUX_BTN_SIDE: u32   = 0x113; #const
    LINUX_BTN_EXTRA: u32  = 0x114; #const

    init_wayland_display() {
        wayland_registry_listener = {
            global = on_wayland_registry_global;
            global_remove = on_wayland_registry_global_remove;
        }
        wayland_xdg_wm_base_listener = {
            ping = on_wayland_xdg_wm_base_ping;
        }
        wayland_xdg_surface_listener = {
            configure = on_wayland_xdg_surface_configure;
        }
        wayland_xdg_toplevel_listener = {
            configure = on_wayland_xdg_toplevel_configure;
            close = on_wayland_xdg_toplevel_close;
            configure_bounds = on_wayland_xdg_toplevel_configure_bounds;
            wm_capabilities = on_wayland_xdg_toplevel_wm_capabilities;
        }
        wayland_seat_listener = {
            capabilities = on_wayland_seat_capabilities;
            name = on_wayland_seat_name;
        }
        wayland_keyboard_listener = {
            keymap = on_wayland_keyboard_keymap;
            enter = on_wayland_keyboard_enter;
            leave = on_wayland_keyboard_leave;
            key = on_wayland_keyboard_key;
            modifiers = on_wayland_keyboard_modifiers;
            repeat_info = on_wayland_keyboard_repeat_info;
        }
        wayland_pointer_listener = {
            enter = on_wayland_pointer_enter;
            leave = on_wayland_pointer_leave;
            motion = on_wayland_pointer_motion;
            button = on_wayland_pointer_button;
            axis = on_wayland_pointer_axis;
            frame = on_wayland_pointer_frame;
            axis_source = on_wayland_pointer_axis_source;
            axis_stop = on_wayland_pointer_axis_stop;
            axis_discrete = on_wayland_pointer_axis_discrete;
            axis_value120 = on_wayland_pointer_axis_value120;
            axis_relative_direction = on_wayland_pointer_axis_relative_direction;
        }
        wayland_output_listener = {
            geometry = on_wayland_output_geometry;
            mode = on_wayland_output_mode;
            done = on_wayland_output_done;
            scale = on_wayland_output_scale;
            name = on_wayland_output_name;
            description = on_wayland_output_description;
        }
        wayland_data_device_listener = {
            data_offer = on_wayland_data_device_data_offer;
            enter = on_wayland_data_device_enter;
            leave = on_wayland_data_device_leave;
            motion = on_wayland_data_device_motion;
            drop = on_wayland_data_device_drop;
            selection = on_wayland_data_device_selection;
        }
        wayland_data_source_listener = {
            target = on_wayland_data_source_target;
            send = on_wayland_data_source_send;
            cancelled = on_wayland_data_source_cancelled;
            dnd_drop_performed = on_wayland_data_source_dnd_drop_performed;
            dnd_finished = on_wayland_data_source_dnd_finished;
            action = on_wayland_data_source_action;
        }
        wayland_data_offer_listener = {
            offer = on_wayland_data_offer_offer;
            source_actions = on_wayland_data_offer_source_actions;
            action = on_wayland_data_offer_action;
        }

        wayland_xkb_context = xkb_context_new(xkb_context_flags.XKB_CONTEXT_NO_FLAGS);

        wayland_registry = wl_display_get_registry(window.wl_display);
        wl_registry_add_listener(wayland_registry, &wayland_registry_listener, null);
        wl_display_roundtrip(window.wl_display);

        if wayland_data_device_manager != null && wayland_seat != null {
            wayland_data_device = wl_data_device_manager_get_data_device(wayland_data_device_manager, wayland_seat);
            wl_data_device_add_listener(wayland_data_device, &wayland_data_device_listener, null);
        }

        wl_display_roundtrip(window.wl_display);

        if display_width == 0 || display_height == 0 {
            display_width = 1920;
            display_height = 1080;
        }

        wayland_fd = wl_display_get_fd(window.wl_display);
        if window_update_read_pipe > wayland_fd {
            fd_listen_count = window_update_read_pipe + 1;
        }
        else {
            fd_listen_count = wayland_fd + 1;
        }
    }

    create_wayland_window() {
        if wayland_compositor == null || wayland_xdg_wm_base == null {
            log("Wayland compositor or xdg_wm_base not available\n");
            exit_program(1);
        }

        window.wl_surface = wl_compositor_create_surface(wayland_compositor);
        wayland_xdg_surface = xdg_wm_base_get_xdg_surface(wayland_xdg_wm_base, window.wl_surface);
        xdg_surface_add_listener(wayland_xdg_surface, &wayland_xdg_surface_listener, null);

        wayland_xdg_toplevel = xdg_surface_get_toplevel(wayland_xdg_surface);
        xdg_toplevel_add_listener(wayland_xdg_toplevel, &wayland_xdg_toplevel_listener, null);

        xdg_toplevel_set_title(wayland_xdg_toplevel, application_name.data);
        xdg_toplevel_set_app_id(wayland_xdg_toplevel, application_name.data);

        if wayland_decoration_manager {
            wayland_toplevel_decoration = zxdg_decoration_manager_v1_get_toplevel_decoration(wayland_decoration_manager, wayland_xdg_toplevel);
            if wayland_toplevel_decoration {
                zxdg_toplevel_decoration_v1_set_mode(wayland_toplevel_decoration, zxdg_toplevel_decoration_v1_mode.ZXDG_TOPLEVEL_DECORATION_V1_MODE_SERVER_SIDE);
            }
        }

        set_wayland_window_icon();
        create_wayland_cursor();

        wl_surface_commit(window.wl_surface);
        while !wayland_configured {
            if wl_display_dispatch(window.wl_display) < 0 break;
        }
    }

    bool is_mmap_error(void* pointer) #inline {
        address := cast(s64, pointer);
        return address < 0 && address >= -4095;
    }

    create_wayland_cursor() {
        if wayland_compositor == null || wayland_shm == null return;

        cursor_size: s32 = 16;
        stride := cursor_size * 4;
        byte_size := cast(u64, stride * cursor_size);

        cursor_memfd_name := "editor-cursor"; #const
        fd := memfd_create(cursor_memfd_name.data, 1);
        if fd < 0 return;

        if ftruncate(fd, byte_size) != 0 {
            close(fd);
            return;
        }

        mapped := mmap(null, byte_size, Prot.PROT_READ | Prot.PROT_WRITE, MmapFlags.MAP_SHARED, fd, 0);
        if is_mmap_error(mapped) {
            close(fd);
            return;
        }

        outline: Array<u16> = [
            0x8000, 0xC000, 0xA000, 0x9000,
            0x8800, 0x8400, 0x8200, 0x8100,
            0x8080, 0x8040, 0x83C0, 0x9200,
            0xA900, 0xC900, 0x0480, 0x0300
        ]
        fill: Array<u16> = [
            0x0000, 0x0000, 0x4000, 0x6000,
            0x7000, 0x7800, 0x7C00, 0x7E00,
            0x7F00, 0x7F80, 0x7C00, 0x6C00,
            0x4600, 0x0600, 0x0300, 0x0000
        ]

        pixels := cast(u32*, mapped);
        each row in cursor_size {
            outline_bits := outline[row];
            fill_bits := fill[row];
            each column in cursor_size {
                mask := cast(u16, 0x8000 >> column);
                pixel: u32 = 0x00000000;
                if (outline_bits & mask) != 0 {
                    pixel = 0xFF000000;
                }
                else if (fill_bits & mask) != 0 {
                    pixel = 0xFFFFFFFF;
                }
                pixels[row * cursor_size + column] = pixel;
            }
        }
        munmap(mapped, byte_size);

        pool := wl_shm_create_pool(wayland_shm, fd, cast(s32, byte_size));
        close(fd);
        if pool == null return;

        wayland_cursor_buffer = wl_shm_pool_create_buffer(pool, 0, cursor_size, cursor_size, stride, cast(u32, wl_shm_format.WL_SHM_FORMAT_ARGB8888));
        wl_shm_pool_destroy(pool);
        if wayland_cursor_buffer == null return;

        wayland_cursor_surface = wl_compositor_create_surface(wayland_compositor);
        if wayland_cursor_surface == null {
            wl_buffer_destroy(wayland_cursor_buffer);
            wayland_cursor_buffer = null;
            return;
        }

        wl_surface_attach(wayland_cursor_surface, wayland_cursor_buffer, 0, 0);
        wl_surface_damage(wayland_cursor_surface, 0, 0, cursor_size, cursor_size);
        wl_surface_commit(wayland_cursor_surface);
    }

    set_wayland_window_icon() {
        if wayland_icon_manager == null || wayland_shm == null || wayland_xdg_toplevel == null return;

        icon_bits: u8*;
        #if DEVELOPER {
            program_directory := get_program_directory();
            icon_file_path := temp_string(program_directory, "/Editor.bmp");
            found, icon_file := read_file(icon_file_path, allocate);
            if !found return;
            defer free_allocation(icon_file.data);
            icon_bits = icon_file.data;
        }
        else {
            icon_bits = __icon_bitmap.data;
        }

        icon_header := cast(BitmapHeader*, icon_bits);
        width := cast(s32, icon_header.width1);
        height := cast(s32, icon_header.height1);
        if width <= 0 || height <= 0 || width != height return;

        stride := width * 4;
        byte_size := cast(u64, stride * height);

        icon_memfd_name := "editor-icon"; #const
        fd := memfd_create(icon_memfd_name.data, 1);
        if fd < 0 return;

        if ftruncate(fd, byte_size) != 0 {
            close(fd);
            return;
        }

        mapped := mmap(null, byte_size, Prot.PROT_READ | Prot.PROT_WRITE, MmapFlags.MAP_SHARED, fd, 0);
        if is_mmap_error(mapped) {
            close(fd);
            return;
        }

        destination := cast(u32*, mapped);
        bitmap_data := cast(u32*, icon_bits + icon_header.offset1);
        each x in width {
            each y in height {
                destination[x + (height - 1 - y) * width] = bitmap_data[x + y * width];
            }
        }
        munmap(mapped, byte_size);

        pool := wl_shm_create_pool(wayland_shm, fd, cast(s32, byte_size));
        close(fd);
        if pool == null return;

        wayland_icon_buffer = wl_shm_pool_create_buffer(pool, 0, width, height, stride, cast(u32, wl_shm_format.WL_SHM_FORMAT_ARGB8888));
        wl_shm_pool_destroy(pool);
        if wayland_icon_buffer == null return;

        wayland_toplevel_icon = xdg_toplevel_icon_manager_v1_create_icon(wayland_icon_manager);
        if wayland_toplevel_icon == null return;

        xdg_toplevel_icon_v1_add_buffer(wayland_toplevel_icon, wayland_icon_buffer, 1);
        xdg_toplevel_icon_manager_v1_set_icon(wayland_icon_manager, wayland_xdg_toplevel, wayland_toplevel_icon);
    }

    release_wayland_keyboard() {
        if wayland_keyboard == null return;
        if wl_proxy_get_version(cast(wl_proxy*, wayland_keyboard)) >= 3 {
            wl_keyboard_release(wayland_keyboard);
        }
        else {
            wl_keyboard_destroy(wayland_keyboard);
        }
        wayland_keyboard = null;
    }

    release_wayland_pointer() {
        if wayland_pointer == null return;
        if wl_proxy_get_version(cast(wl_proxy*, wayland_pointer)) >= 3 {
            wl_pointer_release(wayland_pointer);
        }
        else {
            wl_pointer_destroy(wayland_pointer);
        }
        wayland_pointer = null;
    }

    close_wayland_window() {
        if wayland_has_pending_clipboard && wayland_pending_clipboard.data != null {
            free_allocation(wayland_pending_clipboard.data);
            wayland_pending_clipboard = empty_string;
            wayland_has_pending_clipboard = false;
        }
        if wayland_cursor_surface {
            wl_surface_destroy(wayland_cursor_surface);
            wayland_cursor_surface = null;
        }
        if wayland_cursor_buffer {
            wl_buffer_destroy(wayland_cursor_buffer);
            wayland_cursor_buffer = null;
        }
        if wayland_toplevel_icon {
            xdg_toplevel_icon_v1_destroy(wayland_toplevel_icon);
            wayland_toplevel_icon = null;
        }
        if wayland_icon_buffer {
            wl_buffer_destroy(wayland_icon_buffer);
            wayland_icon_buffer = null;
        }
        if wayland_icon_manager {
            xdg_toplevel_icon_manager_v1_destroy(wayland_icon_manager);
            wayland_icon_manager = null;
        }
        if wayland_shm {
            wl_shm_destroy(wayland_shm);
            wayland_shm = null;
        }
        if wayland_toplevel_decoration {
            zxdg_toplevel_decoration_v1_destroy(wayland_toplevel_decoration);
            wayland_toplevel_decoration = null;
        }
        if wayland_decoration_manager {
            zxdg_decoration_manager_v1_destroy(wayland_decoration_manager);
            wayland_decoration_manager = null;
        }
        if wayland_xdg_toplevel {
            xdg_toplevel_destroy(wayland_xdg_toplevel);
            wayland_xdg_toplevel = null;
        }
        if wayland_xdg_surface {
            xdg_surface_destroy(wayland_xdg_surface);
            wayland_xdg_surface = null;
        }
        if window.wl_surface {
            wl_surface_destroy(window.wl_surface);
            window.wl_surface = null;
        }
        if wayland_data_source {
            wl_data_source_destroy(wayland_data_source);
            wayland_data_source = null;
        }
        if wayland_pending_offer {
            wl_data_offer_destroy(wayland_pending_offer);
            wayland_pending_offer = null;
        }
        if wayland_selection_offer {
            wl_data_offer_destroy(wayland_selection_offer);
            wayland_selection_offer = null;
        }
        if wayland_data_device {
            if wl_proxy_get_version(cast(wl_proxy*, wayland_data_device)) >= 2 {
                wl_data_device_release(wayland_data_device);
            }
            else {
                wl_data_device_destroy(wayland_data_device);
            }
            wayland_data_device = null;
        }
        if wayland_data_device_manager {
            wl_data_device_manager_destroy(wayland_data_device_manager);
            wayland_data_device_manager = null;
        }
        release_wayland_keyboard();
        release_wayland_pointer();
        if wayland_seat {
            if wl_proxy_get_version(cast(wl_proxy*, wayland_seat)) >= 5 {
                wl_seat_release(wayland_seat);
            }
            else {
                wl_seat_destroy(wayland_seat);
            }
            wayland_seat = null;
        }
        if wayland_output {
            if wl_proxy_get_version(cast(wl_proxy*, wayland_output)) >= 3 {
                wl_output_release(wayland_output);
            }
            else {
                wl_output_destroy(wayland_output);
            }
            wayland_output = null;
        }
        if wayland_xdg_wm_base {
            xdg_wm_base_destroy(wayland_xdg_wm_base);
            wayland_xdg_wm_base = null;
        }
        if wayland_compositor {
            wl_compositor_destroy(wayland_compositor);
            wayland_compositor = null;
        }
        if wayland_registry {
            wl_registry_destroy(wayland_registry);
            wayland_registry = null;
        }
        if wayland_xkb_state {
            xkb_state_unref(wayland_xkb_state);
            wayland_xkb_state = null;
        }
        if wayland_xkb_keymap {
            xkb_keymap_unref(wayland_xkb_keymap);
            wayland_xkb_keymap = null;
        }
        if wayland_xkb_context {
            xkb_context_unref(wayland_xkb_context);
            wayland_xkb_context = null;
        }
        if window.wl_display {
            wl_display_disconnect(window.wl_display);
            window.wl_display = null;
        }
    }

    handle_wayland_inputs() {
        while wl_display_prepare_read(window.wl_display) != 0 {
            wl_display_dispatch_pending(window.wl_display);
        }
        wl_display_flush(window.wl_display);

        fd_set: Fd_Set;
        clear_fd_set(&fd_set);
        set_fd_set(&fd_set, wayland_fd);
        set_fd_set(&fd_set, window_update_read_pipe);

        timeout: Timeval = { tv_sec = 10; }
        if wayland_repeat_active && wayland_repeat_rate > 0 {
            now := get_performance_counter();
            if now >= wayland_repeat_next_time {
                timeout = { tv_sec = 0; tv_usec = 0; }
            }
            else {
                frequency := get_performance_frequency();
                remaining_ticks := wayland_repeat_next_time - now;
                remaining_microseconds := (remaining_ticks * 1000000) / frequency;
                timeout = {
                    tv_sec = remaining_microseconds / 1000000;
                    tv_usec = remaining_microseconds % 1000000;
                }
            }
        }

        ready := select(fd_listen_count, &fd_set, null, null, &timeout);

        if ready > 0 && is_fd_set(&fd_set, wayland_fd) {
            if wl_display_read_events(window.wl_display) < 0 {
                signal_shutdown();
                return;
            }
            wl_display_dispatch_pending(window.wl_display);
        }
        else {
            wl_display_cancel_read(window.wl_display);
        }

        if ready > 0 && is_fd_set(&fd_set, window_update_read_pipe) {
            buffer: CArray<u8>[100];
            read(window_update_read_pipe, &buffer, buffer.length);
        }

        apply_pending_wayland_clipboard();

        if wayland_repeat_active && wayland_repeat_rate > 0 {
            now := get_performance_counter();
            if now >= wayland_repeat_next_time {
                dispatch_wayland_key(wayland_repeat_keycode, PressState.Down | PressState.Held);
                interval_ticks := get_performance_frequency() / cast(u64, wayland_repeat_rate);
                wayland_repeat_next_time = now + interval_ticks;
            }
        }
    }

    float, float get_wayland_cursor_position() {
        return convert_coordinates(cast(int, wayland_pointer_x), cast(int, wayland_pointer_y));
    }

    on_wayland_registry_global(void* data, wl_registry* registry, u32 name, u8* interface_name_pointer, u32 version) {
        interface_name := convert_c_string(interface_name_pointer);
        if interface_name == "wl_compositor" {
            bind_version: u32 = 4;
            if version < bind_version bind_version = version;
            wayland_compositor = cast(wl_compositor*, wl_registry_bind(registry, name, &wl_compositor_interface, bind_version));
        }
        else if interface_name == "xdg_wm_base" {
            bind_version: u32 = 1;
            if version < bind_version bind_version = version;
            wayland_xdg_wm_base = cast(xdg_wm_base*, wl_registry_bind(registry, name, &xdg_wm_base_interface, bind_version));
            xdg_wm_base_add_listener(wayland_xdg_wm_base, &wayland_xdg_wm_base_listener, null);
        }
        else if interface_name == "zxdg_decoration_manager_v1" {
            wayland_decoration_manager = cast(zxdg_decoration_manager_v1*, wl_registry_bind(registry, name, &zxdg_decoration_manager_v1_interface, 1));
        }
        else if interface_name == "wl_shm" && wayland_shm == null {
            wayland_shm = cast(wl_shm*, wl_registry_bind(registry, name, &wl_shm_interface, 1));
        }
        else if interface_name == "xdg_toplevel_icon_manager_v1" && wayland_icon_manager == null {
            wayland_icon_manager = cast(xdg_toplevel_icon_manager_v1*, wl_registry_bind(registry, name, &xdg_toplevel_icon_manager_v1_interface, 1));
        }
        else if interface_name == "wl_seat" && wayland_seat == null {
            bind_version: u32 = 5;
            if version < bind_version bind_version = version;
            wayland_seat = cast(wl_seat*, wl_registry_bind(registry, name, &wl_seat_interface, bind_version));
            wl_seat_add_listener(wayland_seat, &wayland_seat_listener, null);
        }
        else if interface_name == "wl_output" && wayland_output == null {
            bind_version: u32 = 2;
            if version < bind_version bind_version = version;
            wayland_output = cast(wl_output*, wl_registry_bind(registry, name, &wl_output_interface, bind_version));
            wl_output_add_listener(wayland_output, &wayland_output_listener, null);
        }
        else if interface_name == "wl_data_device_manager" && wayland_data_device_manager == null {
            bind_version: u32 = 3;
            if version < bind_version bind_version = version;
            wayland_data_device_manager = cast(wl_data_device_manager*, wl_registry_bind(registry, name, &wl_data_device_manager_interface, bind_version));
        }
    }

    on_wayland_registry_global_remove(void* data, wl_registry* registry, u32 name) {}

    on_wayland_xdg_wm_base_ping(void* data, xdg_wm_base* wm_base, u32 serial) {
        xdg_wm_base_pong(wm_base, serial);
    }

    on_wayland_xdg_surface_configure(void* data, xdg_surface* surface, u32 serial) {
        xdg_surface_ack_configure(surface, serial);
        wayland_configured = true;

        pending_width := wayland_pending_width;
        pending_height := wayland_pending_height;
        wayland_pending_width = 0;
        wayland_pending_height = 0;

        if pending_width > 0 && pending_height > 0 {
            new_width := cast(u32, pending_width);
            new_height := cast(u32, pending_height);
            if settings.window_width != new_width || settings.window_height != new_height {
                resize_window(new_width, new_height);
            }
        }
    }

    on_wayland_xdg_toplevel_configure(void* data, xdg_toplevel* toplevel, s32 width, s32 height, wl_array* states) {
        if width > 0  wayland_pending_width = width;
        if height > 0 wayland_pending_height = height;
    }

    on_wayland_xdg_toplevel_close(void* data, xdg_toplevel* toplevel) {
        signal_shutdown();
    }

    on_wayland_xdg_toplevel_configure_bounds(void* data, xdg_toplevel* toplevel, s32 width, s32 height) {}

    on_wayland_xdg_toplevel_wm_capabilities(void* data, xdg_toplevel* toplevel, wl_array* capabilities) {}

    on_wayland_output_geometry(void* data, wl_output* output, s32 x, s32 y, s32 physical_width, s32 physical_height, s32 subpixel, u8* make, u8* model, s32 transform) {}

    on_wayland_output_mode(void* data, wl_output* output, u32 flags, s32 width, s32 height, s32 refresh) {
        if (flags & cast(u32, wl_output_mode.WL_OUTPUT_MODE_CURRENT)) != 0 {
            if width > 0 && height > 0 {
                display_width = cast(u32, width);
                display_height = cast(u32, height);
            }
        }
    }

    on_wayland_output_done(void* data, wl_output* output) {}
    on_wayland_output_scale(void* data, wl_output* output, s32 factor) {}
    on_wayland_output_name(void* data, wl_output* output, u8* name) {}
    on_wayland_output_description(void* data, wl_output* output, u8* description) {}

    on_wayland_seat_capabilities(void* data, wl_seat* seat, u32 capabilities) {
        has_keyboard := (capabilities & cast(u32, wl_seat_capability.WL_SEAT_CAPABILITY_KEYBOARD)) != 0;
        if has_keyboard && wayland_keyboard == null {
            wayland_keyboard = wl_seat_get_keyboard(seat);
            wl_keyboard_add_listener(wayland_keyboard, &wayland_keyboard_listener, null);
        }
        else if !has_keyboard && wayland_keyboard != null {
            release_wayland_keyboard();
            wayland_repeat_active = false;
            wayland_current_mod_code = ModCode.None;
        }

        has_pointer := (capabilities & cast(u32, wl_seat_capability.WL_SEAT_CAPABILITY_POINTER)) != 0;
        if has_pointer && wayland_pointer == null {
            wayland_pointer = wl_seat_get_pointer(seat);
            wl_pointer_add_listener(wayland_pointer, &wayland_pointer_listener, null);
        }
        else if !has_pointer && wayland_pointer != null {
            release_wayland_pointer();
        }
    }

    on_wayland_seat_name(void* data, wl_seat* seat, u8* name) {}

    on_wayland_keyboard_keymap(void* data, wl_keyboard* keyboard, u32 format, s32 fd, u32 size) {
        defer close(fd);

        if format != cast(u32, wl_keyboard_keymap_format.WL_KEYBOARD_KEYMAP_FORMAT_XKB_V1) || wayland_xkb_context == null {
            return;
        }

        mapped := mmap(null, cast(u64, size), Prot.PROT_READ, MmapFlags.MAP_PRIVATE, fd, 0);
        if is_mmap_error(mapped) {
            return;
        }
        defer munmap(mapped, cast(u64, size));

        new_keymap := xkb_keymap_new_from_string(wayland_xkb_context, cast(u8*, mapped), xkb_keymap_format.XKB_KEYMAP_FORMAT_TEXT_V1, xkb_keymap_compile_flags.XKB_KEYMAP_COMPILE_NO_FLAGS);
        if new_keymap == null return;

        new_state := xkb_state_new(new_keymap);
        if new_state == null {
            xkb_keymap_unref(new_keymap);
            return;
        }

        if wayland_xkb_state  xkb_state_unref(wayland_xkb_state);
        if wayland_xkb_keymap xkb_keymap_unref(wayland_xkb_keymap);

        wayland_xkb_keymap = new_keymap;
        wayland_xkb_state = new_state;
    }

    on_wayland_keyboard_enter(void* data, wl_keyboard* keyboard, u32 serial, wl_surface* surface, wl_array* keys) {
        wayland_last_input_serial = serial;
    }

    on_wayland_keyboard_leave(void* data, wl_keyboard* keyboard, u32 serial, wl_surface* surface) {
        wayland_repeat_active = false;
        wayland_current_mod_code = ModCode.None;
    }

    on_wayland_keyboard_key(void* data, wl_keyboard* keyboard, u32 serial, u32 time, u32 key, u32 state) {
        wayland_last_input_serial = serial;
        xkb_keycode := key + 8;

        if state == cast(u32, wl_keyboard_key_state.WL_KEYBOARD_KEY_STATE_PRESSED) {
            dispatch_wayland_key(xkb_keycode, PressState.Down);

            if wayland_repeat_rate > 0 && wayland_xkb_keymap != null && xkb_keymap_key_repeats(wayland_xkb_keymap, xkb_keycode) != 0 {
                wayland_repeat_active = true;
                wayland_repeat_keycode = xkb_keycode;
                delay_ticks := (cast(u64, wayland_repeat_delay) * get_performance_frequency()) / 1000;
                wayland_repeat_next_time = get_performance_counter() + delay_ticks;
            }
        }
        else if state == cast(u32, wl_keyboard_key_state.WL_KEYBOARD_KEY_STATE_RELEASED) {
            if wayland_repeat_active && wayland_repeat_keycode == xkb_keycode {
                wayland_repeat_active = false;
            }
            dispatch_wayland_key(xkb_keycode, PressState.Up);
        }
    }

    on_wayland_keyboard_modifiers(void* data, wl_keyboard* keyboard, u32 serial, u32 mods_depressed, u32 mods_latched, u32 mods_locked, u32 group) {
        if wayland_xkb_state == null return;

        xkb_state_update_mask(wayland_xkb_state, mods_depressed, mods_latched, mods_locked, 0, 0, group);

        mod_code: ModCode;
        if xkb_state_mod_name_is_active(wayland_xkb_state, XKB_MOD_NAME_SHIFT.data, xkb_state_component.XKB_STATE_MODS_EFFECTIVE) > 0 {
            mod_code |= ModCode.Shift;
        }
        if xkb_state_mod_name_is_active(wayland_xkb_state, XKB_MOD_NAME_CTRL.data, xkb_state_component.XKB_STATE_MODS_EFFECTIVE) > 0 {
            mod_code |= ModCode.Control;
        }
        if xkb_state_mod_name_is_active(wayland_xkb_state, XKB_MOD_NAME_ALT.data, xkb_state_component.XKB_STATE_MODS_EFFECTIVE) > 0 {
            mod_code |= ModCode.Alt;
        }
        wayland_current_mod_code = mod_code;
    }

    on_wayland_keyboard_repeat_info(void* data, wl_keyboard* keyboard, s32 rate, s32 delay) {
        wayland_repeat_rate = rate;
        wayland_repeat_delay = delay;
    }

    dispatch_wayland_key(u32 xkb_keycode, PressState state) {
        if wayland_xkb_state == null return;

        keysym: u32 = XKB_KEYSYM_NO_SYMBOL;
        if wayland_xkb_keymap {
            layout := xkb_state_key_get_layout(wayland_xkb_state, xkb_keycode);
            symbols: u32*;
            symbol_count := xkb_keymap_key_get_syms_by_level(wayland_xkb_keymap, xkb_keycode, layout, 0, &symbols);
            if symbol_count > 0 && symbols != null {
                keysym = symbols[0];
            }
            else {
                keysym = xkb_state_key_get_one_sym(wayland_xkb_state, xkb_keycode);
            }
        }
        else {
            keysym = xkb_state_key_get_one_sym(wayland_xkb_state, xkb_keycode);
        }

        key_code, mod_code := convert_codes(cast(u64, keysym), wayland_current_mod_code);

        character_buffer: CArray<u8>[64];
        character_string: string;
        if state & PressState.Down {
            character_length := xkb_state_key_get_utf8(wayland_xkb_state, xkb_keycode, &character_buffer, cast(u64, character_buffer.length));
            if character_length > 0 {
                if character_length >= character_buffer.length {
                    overflow_buffer: u8* = temp_allocate(cast(u64, character_length + 1));
                    character_length = xkb_state_key_get_utf8(wayland_xkb_state, xkb_keycode, overflow_buffer, cast(u64, character_length + 1));
                    if character_length > 0 {
                        character_string = { length = character_length; data = overflow_buffer; }
                    }
                }
                else {
                    character_string = { length = character_length; data = &character_buffer; }
                }
            }
        }

        handle_key_event(state, key_code, mod_code, character_string);
    }

    on_wayland_pointer_enter(void* data, wl_pointer* pointer, u32 serial, wl_surface* surface, s32 surface_x, s32 surface_y) {
        wayland_last_input_serial = serial;
        wayland_pointer_x = wl_fixed_to_double(surface_x);
        wayland_pointer_y = wl_fixed_to_double(surface_y);
        if wayland_cursor_surface != null {
            wl_pointer_set_cursor(pointer, serial, wayland_cursor_surface, 0, 0);
        }
    }

    on_wayland_pointer_leave(void* data, wl_pointer* pointer, u32 serial, wl_surface* surface) {
        wayland_scroll_x = 0.0;
        wayland_scroll_y = 0.0;
    }

    on_wayland_pointer_motion(void* data, wl_pointer* pointer, u32 time, s32 surface_x, s32 surface_y) {
        wayland_pointer_x = wl_fixed_to_double(surface_x);
        wayland_pointer_y = wl_fixed_to_double(surface_y);
    }

    on_wayland_pointer_button(void* data, wl_pointer* pointer, u32 serial, u32 time, u32 button, u32 state) {
        wayland_last_input_serial = serial;

        press_state := PressState.Up;
        if state == cast(u32, wl_pointer_button_state.WL_POINTER_BUTTON_STATE_PRESSED) {
            press_state = PressState.Down;
        }

        mouse_button: MouseButton;
        switch button {
            case LINUX_BTN_LEFT;   mouse_button = MouseButton.Left;
            case LINUX_BTN_MIDDLE; mouse_button = MouseButton.Middle;
            case LINUX_BTN_RIGHT;  mouse_button = MouseButton.Right;
            case LINUX_BTN_SIDE;   mouse_button = MouseButton.Button4;
            case LINUX_BTN_EXTRA;  mouse_button = MouseButton.Button5;
            default; return;
        }

        x, y := convert_coordinates(cast(int, wayland_pointer_x), cast(int, wayland_pointer_y));
        handle_mouse_button(press_state, mouse_button, wayland_current_mod_code, x, y);
    }

    on_wayland_pointer_axis(void* data, wl_pointer* pointer, u32 time, u32 axis, s32 value) {
        if value == 0 return;

        scroll_step: float64 = 10.0; #const
        delta := wl_fixed_to_double(value);

        if axis == cast(u32, wl_pointer_axis.WL_POINTER_AXIS_VERTICAL_SCROLL) {
            wayland_scroll_y += delta;
            while wayland_scroll_y <= -scroll_step {
                handle_mouse_scroll(ScrollDirection.Up, wayland_current_mod_code);
                wayland_scroll_y += scroll_step;
            }
            while wayland_scroll_y >= scroll_step {
                handle_mouse_scroll(ScrollDirection.Down, wayland_current_mod_code);
                wayland_scroll_y -= scroll_step;
            }
        }
        else if axis == cast(u32, wl_pointer_axis.WL_POINTER_AXIS_HORIZONTAL_SCROLL) {
            wayland_scroll_x += delta;
            while wayland_scroll_x <= -scroll_step {
                handle_mouse_scroll(ScrollDirection.Left, wayland_current_mod_code);
                wayland_scroll_x += scroll_step;
            }
            while wayland_scroll_x >= scroll_step {
                handle_mouse_scroll(ScrollDirection.Right, wayland_current_mod_code);
                wayland_scroll_x -= scroll_step;
            }
        }
    }

    on_wayland_pointer_frame(void* data, wl_pointer* pointer) {}
    on_wayland_pointer_axis_source(void* data, wl_pointer* pointer, u32 axis_source) {}
    on_wayland_pointer_axis_stop(void* data, wl_pointer* pointer, u32 time, u32 axis) {
        if axis == cast(u32, wl_pointer_axis.WL_POINTER_AXIS_VERTICAL_SCROLL) {
            wayland_scroll_y = 0.0;
        }
        else if axis == cast(u32, wl_pointer_axis.WL_POINTER_AXIS_HORIZONTAL_SCROLL) {
            wayland_scroll_x = 0.0;
        }
    }
    on_wayland_pointer_axis_discrete(void* data, wl_pointer* pointer, u32 axis, s32 discrete) {}
    on_wayland_pointer_axis_value120(void* data, wl_pointer* pointer, u32 axis, s32 value120) {}
    on_wayland_pointer_axis_relative_direction(void* data, wl_pointer* pointer, u32 axis, u32 direction) {}

    on_wayland_data_device_data_offer(void* data, wl_data_device* data_device, wl_data_offer* id) {
        if wayland_pending_offer != null && wayland_pending_offer != id {
            wl_data_offer_destroy(wayland_pending_offer);
        }
        wayland_pending_offer = id;
        wayland_pending_offer_mime = empty_string;
        if id {
            wl_data_offer_add_listener(id, &wayland_data_offer_listener, null);
        }
    }

    on_wayland_data_device_enter(void* data, wl_data_device* data_device, u32 serial, wl_surface* surface, s32 x, s32 y, wl_data_offer* id) {
        if id != null {
            if id == wayland_pending_offer {
                wayland_pending_offer = null;
                wayland_pending_offer_mime = empty_string;
            }
            wl_data_offer_destroy(id);
        }
    }
    on_wayland_data_device_leave(void* data, wl_data_device* data_device) {}
    on_wayland_data_device_motion(void* data, wl_data_device* data_device, u32 time, s32 x, s32 y) {}
    on_wayland_data_device_drop(void* data, wl_data_device* data_device) {}

    on_wayland_data_device_selection(void* data, wl_data_device* data_device, wl_data_offer* id) {
        if wayland_selection_offer != null && wayland_selection_offer != id {
            wl_data_offer_destroy(wayland_selection_offer);
        }
        wayland_selection_offer = id;
        wayland_selection_mime = empty_string;

        if id == null {
            wayland_owns_selection = false;
            return;
        }

        if id == wayland_pending_offer {
            wayland_selection_mime = wayland_pending_offer_mime;
            wayland_pending_offer = null;
            wayland_pending_offer_mime = empty_string;
        }

        if !wayland_owns_selection && wayland_selection_mime.length > 0 && thread_count > 0 {
            request_wayland_clipboard_read(id, wayland_selection_mime);
        }
    }

    on_wayland_data_offer_offer(void* data, wl_data_offer* data_offer, u8* mime_type_pointer) {
        if data_offer != wayland_pending_offer return;

        mime_type := convert_c_string(mime_type_pointer);
        if mime_type == "text/plain;charset=utf-8" {
            wayland_pending_offer_mime = "text/plain;charset=utf-8";
        }
        else if mime_type == "UTF8_STRING" && wayland_pending_offer_mime != "text/plain;charset=utf-8" {
            wayland_pending_offer_mime = "UTF8_STRING";
        }
        else if mime_type == "text/plain" && wayland_pending_offer_mime.length == 0 {
            wayland_pending_offer_mime = "text/plain";
        }
    }

    on_wayland_data_offer_source_actions(void* data, wl_data_offer* data_offer, u32 source_actions) {}
    on_wayland_data_offer_action(void* data, wl_data_offer* data_offer, u32 dnd_action) {}

    on_wayland_data_source_target(void* data, wl_data_source* data_source, u8* mime_type) {}

    on_wayland_data_source_send(void* data, wl_data_source* data_source, u8* mime_type, s32 fd) {
        if clipboard.value.length > 0 && clipboard.value.data != null {
            bytes_written: u64 = 0;
            while bytes_written < cast(u64, clipboard.value.length) {
                result := write(fd, clipboard.value.data + bytes_written, cast(u64, clipboard.value.length) - bytes_written);
                if result <= 0 break;
                bytes_written += cast(u64, result);
            }
        }
        close(fd);
    }

    on_wayland_data_source_cancelled(void* data, wl_data_source* data_source) {
        if wayland_data_source == data_source {
            wayland_data_source = null;
            wayland_owns_selection = false;
        }
        wl_data_source_destroy(data_source);
    }

    on_wayland_data_source_dnd_drop_performed(void* data, wl_data_source* data_source) {}
    on_wayland_data_source_dnd_finished(void* data, wl_data_source* data_source) {}
    on_wayland_data_source_action(void* data, wl_data_source* data_source, u32 dnd_action) {}

    request_wayland_clipboard_read(wl_data_offer* offer, string mime_type) {
        pipes: Array<int>[2];
        if pipe(pipes.data) != 0 return;

        wl_data_offer_receive(offer, mime_type.data, pipes[1]);
        wl_display_flush(window.wl_display);
        close(pipes[1]);

        job_data: JobData;
        job_data.int = pipes[0];
        queue_work(read_wayland_clipboard_job, job_data);
    }

    read_wayland_clipboard_job(int thread_index, JobData job_data) {
        read_pipe := job_data.int;
        defer close(read_pipe);

        capacity: u64 = 4096;
        length: u64 = 0;
        clipboard_buffer: u8* = allocate(capacity);
        if clipboard_buffer == null return;

        while true {
            if length == capacity {
                new_capacity := capacity * 2;
                clipboard_buffer = reallocate(clipboard_buffer, capacity, new_capacity);
                if clipboard_buffer == null return;
                capacity = new_capacity;
            }

            bytes_read := read(read_pipe, clipboard_buffer + length, capacity - length);
            if bytes_read <= 0 break;
            length += cast(u64, bytes_read);
        }

        if length > 0 {
            clipboard_string: string = { length = cast(s64, length); data = clipboard_buffer; }

            lock_wayland_clipboard();
            if wayland_has_pending_clipboard && wayland_pending_clipboard.data != null {
                free_allocation(wayland_pending_clipboard.data);
            }
            wayland_pending_clipboard = clipboard_string;
            wayland_has_pending_clipboard = true;
            unlock_wayland_clipboard();

            trigger_window_update();
        }
        else {
            free_allocation(clipboard_buffer);
        }
    }

    lock_wayland_clipboard() {
        spins: u32 = 0;
        while compare_exchange(&wayland_clipboard_lock, 1, 0) != 0 {
            spin_backoff(&spins);
        }
    }

    unlock_wayland_clipboard() {
        compare_exchange(&wayland_clipboard_lock, 0, 1);
    }

    apply_pending_wayland_clipboard() {
        if !wayland_has_pending_clipboard return;

        pending_clipboard: string;
        has_pending := false;

        lock_wayland_clipboard();
        if wayland_has_pending_clipboard {
            pending_clipboard = wayland_pending_clipboard;
            wayland_pending_clipboard = empty_string;
            wayland_has_pending_clipboard = false;
            has_pending = true;
        }
        unlock_wayland_clipboard();

        if has_pending {
            if pending_clipboard != clipboard.value {
                set_clipboard(pending_clipboard);
            }
            else if pending_clipboard.data != null {
                free_allocation(pending_clipboard.data);
            }
        }
    }

    // ==================== X11 ====================

    UTF8_STRING: s64;
    TARGETS: s64;
    XSEL_DATA: s64;
    xfd: u64;
    xim: XIM*;
    xic: XIC*;

    XIMPreeditNothing: u64 = 0x0008; #const
    XIMStatusNothing: u64  = 0x0400; #const
    XBufferOverflow: s32   = -1; #const
    XLookupChars: s32      = 2; #const
    XLookupBoth: s32       = 4; #const

    init_x11_display() {
        XInitThreads();
        window.handle = XOpenDisplay(null);

        return_window: u64;
        root_x, root_y, win_x, win_y: s32;
        mask: u32;
        root_window := XDefaultRootWindow(window.handle);
        XQueryPointer(window.handle, root_window, &return_window, &return_window, &root_x, &root_y, &win_x, &win_y, &mask);

        monitor_count: s32;
        monitors := XRRGetMonitors(window.handle, root_window, 1, &monitor_count);

        each i in monitor_count {
            monitor := monitors[i];
            if root_x >= monitor.x && root_x < (monitor.x + monitor.width) && root_y >= monitor.y && root_y < (monitor.y + monitor.height) {
                display_width = monitor.width;
                display_height = monitor.height;
                break;
            }
        }

        XRRFreeMonitors(monitors);

        UTF8_STRING = XInternAtom(window.handle, "UTF8_STRING", 0);
        TARGETS = XInternAtom(window.handle, "TARGETS", 0);
        CLIPBOARD = XInternAtom(window.handle, "CLIPBOARD", 0);
        XSEL_DATA = XInternAtom(window.handle, "XSEL_DATA", 0);
        xfd = XConnectionNumber(window.handle);

        if window_update_read_pipe > xfd {
            fd_listen_count = window_update_read_pipe + 1;
        }
        else {
            fd_listen_count = xfd + 1;
        }
    }

    create_x11_window() {
        screen := XDefaultScreen(window.handle);

        vis: XVisualInfo;
        XMatchVisualInfo(window.handle, screen, 32, 4, &vis);

        default_window := XDefaultRootWindow(window.handle);
        attributes: XSetWindowAttributes = {
            background_pixel = 0x0;
            event_mask = cast(s64, XInputMasks.KeyPressMask | XInputMasks.KeyReleaseMask | XInputMasks.ButtonPressMask | XInputMasks.ButtonReleaseMask | XInputMasks.EnterWindowMask | XInputMasks.LeaveWindowMask | XInputMasks.StructureNotifyMask | XInputMasks.FocusChangeMask | XInputMasks.PropertyChangeMask | XInputMasks.OwnerGrabButtonMask);
            colormap = XCreateColormap(window.handle, default_window, vis.visual, 0);
        }

        window.window = XCreateWindow(window.handle, default_window, 0, 0, settings.window_width, settings.window_height, 0, vis.depth, 1, vis.visual, 0x0000281A, &attributes);
        window.graphics_context = XCreateGC(window.handle, window.window, 0, null);

        // Set the icon for the program
        icon_bits: u8*;
        #if DEVELOPER {
            program_directory := get_program_directory();
            icon_file_path := temp_string(program_directory, "/Editor.bmp");
            found, icon_file := read_file(icon_file_path, allocate);
            icon_bits = icon_file.data;
        }
        else {
            icon_bits = __icon_bitmap.data;
        }

        icon_header := cast(BitmapHeader*, icon_bits);

        hints: XWMHints = {
            flags = 0x7;
            input = 1;
            initial_state = 1;
            icon_pixmap = XCreateBitmapFromData(window.handle, window.window, icon_bits + icon_header.offset1, icon_header.width1, icon_header.height1);
        }

        XSetWMHints(window.handle, window.window, &hints);

        icon_bitmap_array: Array<u64>;
        array_resize(&icon_bitmap_array, icon_header.width1 * icon_header.height1 + 2, allocate);
        icon_bitmap_array[0] = icon_header.width1;
        icon_bitmap_array[1] = icon_header.height1;

        bitmap_data := cast(u32*, icon_bits + icon_header.offset1);
        each x in icon_header.width1 {
            each y in icon_header.height1 {
                icon_bitmap_array[x + (icon_header.height1 - 1 - y) * icon_header.width1 + 2] = bitmap_data[x + y * icon_header.width1];
            }
        }

        net_wm_icon := XInternAtom(window.handle, "_NET_WM_ICON", 1);
        XChangeProperty(window.handle, window.window, net_wm_icon, 6, 32, 0, cast(u8*, icon_bitmap_array.data), icon_bitmap_array.length);

        free_allocation(icon_bitmap_array.data);

        #if DEVELOPER {
            free_allocation(icon_file.data);
        }

        // Name the window
        name: XTextProperty;
        XStringListToTextProperty(&application_name.data, 1, &name);
        XSetWMName(window.handle, window.window, &name);

        XConvertSelection(window.handle, CLIPBOARD, UTF8_STRING, XSEL_DATA, window.window, 0);

        setlocale(0, "".data);
        XSetLocaleModifiers("".data);
        xim = XOpenIM(window.handle, null, null, null);
        if xim {
            input_style: u64 = XIMPreeditNothing | XIMStatusNothing;
            xic = XCreateIC(xim, "inputStyle".data, input_style, "clientWindow".data, window.window, "focusWindow".data, window.window, null);
            if xic {
                XSetICFocus(xic);
            }
        }

        XMapRaised(window.handle, window.window);
    }

    close_x11_window() {
        if xic {
            XDestroyIC(xic);
            xic = null;
        }
        if xim {
            XCloseIM(xim);
            xim = null;
        }
        XFreeGC(window.handle, window.graphics_context);
        XDestroyWindow(window.handle, window.window);
        // XCloseDisplay(window.handle);
    }

    handle_x11_inputs() {
        next_key_is_held := false;
        event: XEvent;

        if XPending(window.handle) == 0 {
            fd_set: Fd_Set;
            clear_fd_set(&fd_set);

            set_fd_set(&fd_set, xfd);
            set_fd_set(&fd_set, window_update_read_pipe);

            timeout: Timeval = {
                tv_sec = 10;
            }
            select(fd_listen_count, &fd_set, null, null, &timeout);

            if is_fd_set(&fd_set, window_update_read_pipe) {
                buffer: CArray<u8>[100];
                read(window_update_read_pipe, &buffer, buffer.length);
            }
        }

        while XPending(window.handle) {
            XNextEvent(window.handle, &event);
            if XFilterEvent(&event, 0) != 0 continue;

            switch event.type {
                case XEventType.KeyPress; {
                    state := PressState.Down;
                    if next_key_is_held {
                        next_key_is_held = false;
                        state |= PressState.Held;
                    }

                    keysym := XLookupKeysym(&event.xkey, 0);
                    key_code, mod_code := convert_codes(keysym, convert_modcode(event.xkey.state));

                    char_buffer: CArray<u8>[64];
                    str: string;
                    if xic {
                        status: s32;
                        lookup_keysym: u64;
                        count := Xutf8LookupString(xic, &event.xkey, &char_buffer, char_buffer.length, &lookup_keysym, &status);
                        if count > 0 && (status == XLookupChars || status == XLookupBoth) {
                            str = { length = count; data = &char_buffer; }
                        }
                        else if status == XBufferOverflow && count > 0 {
                            overflow_buffer: u8* = temp_allocate(cast(u64, count));
                            count = Xutf8LookupString(xic, &event.xkey, overflow_buffer, count, &lookup_keysym, &status);
                            if count > 0 && (status == XLookupChars || status == XLookupBoth) {
                                str = { length = count; data = overflow_buffer; }
                            }
                        }
                    }
                    else {
                        count := XLookupString(&event.xkey, &char_buffer, char_buffer.length, null, null);
                        if count > 0 {
                            str = { length = count; data = &char_buffer; }
                        }
                    }

                    handle_key_event(state, key_code, mod_code, str);
                }
                case XEventType.KeyRelease; {
                    if XEventsQueued(window.handle, QueuedAfterReading) {
                        next_event: XEvent;
                        XPeekEvent(window.handle, &next_event);

                        if next_event.type == XEventType.KeyPress && next_event.xkey.time == event.xkey.time && next_event.xkey.keycode == event.xkey.keycode {
                            next_key_is_held = true;
                            continue;
                        }
                    }

                    keysym := XLookupKeysym(&event.xkey, 0);
                    key_code, mod_code := convert_codes(keysym, convert_modcode(event.xkey.state));
                    str: string;

                    handle_key_event(PressState.Up, key_code, mod_code, str);
                }
                case XEventType.ButtonPress; {
                    mod_code := convert_modcode(event.xbutton.state);
                    if event.xbutton.button == 4 {
                        handle_mouse_scroll(ScrollDirection.Up, mod_code);
                    }
                    else if event.xbutton.button == 5 {
                        handle_mouse_scroll(ScrollDirection.Down, mod_code);
                    }
                    else if event.xbutton.button > 7 {
                        mouse_button := cast(MouseButton, event.xbutton.button - 4);
                        x, y := convert_coordinates(event.xbutton.x, event.xbutton.y);
                        handle_mouse_button(PressState.Down, mouse_button, mod_code, x, y);
                    }
                    else if event.xbutton.button <= 3 {
                        mouse_button := cast(MouseButton, event.xbutton.button);
                        x, y := convert_coordinates(event.xbutton.x, event.xbutton.y);
                        handle_mouse_button(PressState.Down, mouse_button, mod_code, x, y);
                    }
                }
                case XEventType.ButtonRelease; {
                    mod_code := convert_modcode(event.xbutton.state);
                    if event.xbutton.button > 7 {
                        mouse_button := cast(MouseButton, event.xbutton.button - 4);
                        x, y := convert_coordinates(event.xbutton.x, event.xbutton.y);
                        handle_mouse_button(PressState.Up, mouse_button, mod_code, x, y);
                    }
                    else if event.xbutton.button <= 3 {
                        mouse_button := cast(MouseButton, event.xbutton.button);
                        x, y := convert_coordinates(event.xbutton.x, event.xbutton.y);
                        handle_mouse_button(PressState.Up, mouse_button, mod_code, x, y);
                    }
                }
                case XEventType.ConfigureNotify; {
                    if settings.window_width != event.xconfigure.width || settings.window_height != event.xconfigure.height {
                        resize_window(event.xconfigure.width, event.xconfigure.height);
                    }
                }
                case XEventType.EnterNotify; {
                    XGrabKeyboard(window.handle, window.window, 1, 1, 1, 0);
                }
                case XEventType.LeaveNotify; {
                    XUngrabKeyboard(window.handle, 0);
                }
                case XEventType.FocusIn; {
                    if xic {
                        XSetICFocus(xic);
                    }
                    selection_owner := XGetSelectionOwner(window.handle, CLIPBOARD);
                    if selection_owner != window.window {
                        XConvertSelection(window.handle, CLIPBOARD, UTF8_STRING, XSEL_DATA, window.window, 0);
                    }
                }
                case XEventType.FocusOut; {
                    if xic {
                        XUnsetICFocus(xic);
                    }
                }
                case XEventType.SelectionRequest; {
                    request := event.xselectionrequest;
                    if XGetSelectionOwner(window.handle, CLIPBOARD) == window.window && request.selection == CLIPBOARD {
                        send_event: XSelectionEvent = {
                            type = XEventType.SelectionNotify;
                            serial = request.serial;
                            send_event = request.send_event;
                            display = request.display;
                            requestor = request.requestor;
                            selection = request.selection;
                            target = request.target;
                            property = request.property;
                            time = request.time;
                        }
                        if request.property != 0 {
                            if request.target == TARGETS {
                                supported_targets: CArray<s64>[2];
                                supported_targets[0] = TARGETS;
                                supported_targets[1] = UTF8_STRING;
                                XChangeProperty(request.display, request.requestor, request.property, 4, 32, 0, cast(u8*, &supported_targets), 2);
                            }
                            else if request.target == UTF8_STRING {
                                XChangeProperty(request.display, request.requestor, request.property, request.target, 8, 0, clipboard.value.data, clipboard.value.length);
                            }
                            else {
                                send_event.property = 0;
                            }
                        }
                        XSendEvent(window.handle, request.requestor, 0, 0, cast(XEvent*, &send_event));
                    }
                }
                case XEventType.SelectionNotify; {
                    selection := event.xselection;
                    if selection.property != 0 {
                        actual_type, bytes_after, count: u64;
                        actual_format: s32;
                        data: u8*;
                        XGetWindowProperty(selection.display, selection.requestor, selection.property, 0, 0xFFFFFFFF, 0, 0, &actual_type, &actual_format, &count, &bytes_after, &data);

                        if actual_type == UTF8_STRING {
                            clipboard_string: string = { length = count; data = data; }
                            if clipboard_string != clipboard.value {
                                allocate_strings(&clipboard_string);
                                set_clipboard(clipboard_string);
                            }
                        }

                        if data {
                            XFree(data);
                        }
                    }
                }
            }
        }
    }

    float, float get_x11_cursor_position() {
        root_x, root_y, win_x, win_y: s32;
        mask: u32;
        return_window: u64;
        XQueryPointer(window.handle, window.window, &return_window, &return_window, &root_x, &root_y, &win_x, &win_y, &mask);
        return convert_coordinates(win_x, win_y);
    }

    ModCode convert_modcode(ModState mod) {
        mod_code: ModCode;

        if mod & ModState.ShiftMask   mod_code |= ModCode.Shift;
        if mod & ModState.ControlMask mod_code |= ModCode.Control;
        if mod & ModState.Mod1Mask    mod_code |= ModCode.Alt;

        return mod_code;
    }
}
else #if os == OS.Windows {
    // ==================== Win32 ====================

    ignore_next_wm_char := false;
    pending_high_surrogate: u32 = 0;

    init_win32_display() {
        SetProcessDPIAware();
        display_width = GetSystemMetrics(0 /* SM_CXSCREEN */);
        display_height = GetSystemMetrics(1 /* SM_CYSCREEN */);
    }

    create_win32_window() {
        hinstance := GetModuleHandleA(null);
        wide_app_name := utf8_to_utf16_temp(application_name);
        wide_icon_name := utf8_to_utf16_temp("editor");
        window_class: WNDCLASSEXW = {
            cbSize = size_of(WNDCLASSEXW);
            style = WindowClassStyle.CS_VREDRAW | WindowClassStyle.CS_HREDRAW;
            lpfnWndProc = handle_window_inputs;
            hInstance = hinstance;
            hIcon = LoadIconW(hinstance, wide_icon_name);
            hCursor = LoadCursorW(null, 32512);
            lpszClassName = wide_app_name;
        }
        RegisterClassExW(&window_class);

        window.handle = CreateWindowExW(ExtendedWindowStyle.WS_EX_LAYERED, wide_app_name, wide_app_name, WindowStyle.WS_OVERLAPPEDWINDOW, CW_USEDEFAULT, CW_USEDEFAULT, settings.window_width, settings.window_height, null, null, hinstance, null);

        margins: MARGINS = {
            cxLeftWidth = -1;
            cxRightWidth = -1;
            cyTopHeight = -1;
            cyBottomHeight = -1;
        }
        DwmExtendFrameIntoClientArea(window.handle, &margins);
        transparency := cast(u8, clamp(settings.background_transparency, 0.0, 1.0) * 255);
        SetLayeredWindowAttributes(window.handle, 0x0, transparency, 2);

        message: MSG;
        while PeekMessageW(&message, null, 0, 0, RemoveMsg.PM_REMOVE) {
            TranslateMessage(&message);
            DispatchMessageW(&message);
        }
    }

    close_win32_window() {
        CloseWindow(window.handle);
    }

    handle_win32_inputs() {
        message: MSG;

        WaitMessage();

        while PeekMessageW(&message, null, 0, 0, RemoveMsg.PM_REMOVE) {
            if message.message == MessageType.WM_QUIT {
                signal_shutdown();
                return;
            }

            TranslateMessage(&message);
            DispatchMessageW(&message);
        }
    }

    float, float get_win32_cursor_position() {
        point: POINT;
        GetCursorPos(&point);
        return convert_coordinates(point.x, point.y);
    }

    u16* utf8_to_utf16_temp(string text) {
        buffer: u16* = temp_allocate(cast(u64, text.length + 1) * 2);
        write_index: u64 = 0;
        read_index: u64 = 0;
        while read_index < text.length {
            codepoint, byte_length := decode_utf8(text, read_index);
            read_index += byte_length;
            if codepoint < 0x10000 {
                buffer[write_index++] = cast(u16, codepoint);
            }
            else {
                adjusted := codepoint - 0x10000;
                buffer[write_index++] = cast(u16, 0xD800 | (adjusted >> 10));
                buffer[write_index++] = cast(u16, 0xDC00 | (adjusted & 0x3FF));
            }
        }
        buffer[write_index] = 0;
        return buffer;
    }

    s64 handle_window_inputs(Handle* handle, MessageType message, u64 wParam, s64 lParam) {
        result: s64 = 0;

        switch message {
            case MessageType.WM_CLOSE; signal_shutdown();
            case MessageType.WM_NCCALCSIZE; {
                if wParam != 0 {
                    size_params := cast(NCCALCSIZE_PARAMS*, *cast(void**, &lParam));
                    rect := &size_params.rgrc[0];
                    rect.left = rect.left + 1;
                    rect.top = rect.top + 1;
                    rect.right = rect.right - 1;
                    rect.bottom = rect.bottom - 1;
                }
            }
            case MessageType.WM_KEYDOWN;
            case MessageType.WM_SYSKEYDOWN; {
                state := PressState.Down;
                if lParam & 0x40000000 state |= PressState.Held;

                key_code, mod_code := convert_codes(wParam, lParam);
                ignore_next_wm_char = !is_accepting_text_input();
                str: string;

                handle_key_event(state, key_code, mod_code, str);
            }
            case MessageType.WM_CHAR; {
                if ignore_next_wm_char {
                    ignore_next_wm_char = false;
                    return 0;
                }

                code_unit := cast(u32, wParam & 0xFFFF);
                codepoint: u32 = 0;
                if code_unit >= 0xD800 && code_unit <= 0xDBFF {
                    pending_high_surrogate = code_unit;
                    return 0;
                }
                else if code_unit >= 0xDC00 && code_unit <= 0xDFFF {
                    if pending_high_surrogate != 0 {
                        codepoint = 0x10000 + ((pending_high_surrogate - 0xD800) << 10) + (code_unit - 0xDC00);
                        pending_high_surrogate = 0;
                    }
                    else {
                        return 0;
                    }
                }
                else {
                    pending_high_surrogate = 0;
                    codepoint = code_unit;
                }

                if codepoint >= 0x20 && codepoint != 0x7F {
                    utf8_buffer: CArray<u8>[4];
                    utf8_length := encode_utf8(codepoint, &utf8_buffer);
                    str: string = { length = utf8_length; data = &utf8_buffer; }
                    handle_key_event(PressState.Down, KeyCode.Unhandled, ModCode.None, str);
                }
            }
            case MessageType.WM_KEYUP;
            case MessageType.WM_SYSKEYUP; {
                key_code, mod_code := convert_codes(wParam, lParam);
                str: string;

                handle_key_event(PressState.Up, key_code, mod_code, str);
            }
            case MessageType.WM_SYSCHAR;
                result = 0;
            case MessageType.WM_LBUTTONDOWN;
                mouse_button(PressState.Down, MouseButton.Left, wParam, lParam);
            case MessageType.WM_LBUTTONUP;
                mouse_button(PressState.Up, MouseButton.Left, wParam, lParam);
            case MessageType.WM_MBUTTONDOWN;
                mouse_button(PressState.Down, MouseButton.Middle, wParam, lParam);
            case MessageType.WM_MBUTTONUP;
                mouse_button(PressState.Up, MouseButton.Middle, wParam, lParam);
            case MessageType.WM_RBUTTONDOWN;
                mouse_button(PressState.Down, MouseButton.Right, wParam, lParam);
            case MessageType.WM_RBUTTONUP;
                mouse_button(PressState.Up, MouseButton.Right, wParam, lParam);
            case MessageType.WM_XBUTTONDOWN; {
                button := (wParam & 0xFFFF0000) >> 16;
                wParam &= 0xFFFF;
                mouse_button(PressState.Down, cast(MouseButton, 3 + button), wParam, lParam);
            }
            case MessageType.WM_XBUTTONUP; {
                button := (wParam & 0xFFFF0000) >> 16;
                wParam &= 0xFFFF;
                mouse_button(PressState.Up, cast(MouseButton, 3 + button), wParam, lParam);
            }
            case MessageType.WM_MOUSEWHEEL;
                mouse_scroll(ScrollDirection.Down, ScrollDirection.Up, wParam);
            case MessageType.WM_MOUSEHWHEEL;
                mouse_scroll(ScrollDirection.Left, ScrollDirection.Right, wParam);
            case MessageType.WM_SIZE; {
                width: u32 = lParam & 0xFFFF;
                height: u32 = (lParam & 0xFFFF0000) >> 16;
                resize_window(width, height);
            }
            case MessageType.WM_CLIPBOARDUPDATE; {
                if ignore_next_clipboard_event {
                    ignore_next_clipboard_event = false;
                }
                else {
                    get_current_clipboard();
                }
            }
            default;
                result = DefWindowProcW(handle, message, wParam, lParam);
        }

        return result;
    }

    mouse_button(PressState state, MouseButton button, u64 wParam, s64 lParam) {
        x := lParam & 0xFFFF;
        y := (lParam & 0xFFFF0000) >> 16;
        x_pos, y_pos := convert_coordinates(x, y);
        mod_code := convert_mouse_modcode(wParam);
        handle_mouse_button(state, button, mod_code, x_pos, y_pos);
    }

    mouse_scroll(ScrollDirection negative, ScrollDirection positive, u64 wParam) {
        mod_code := convert_mouse_modcode(wParam);
        if wParam & 0x80000000
            handle_mouse_scroll(negative, mod_code);
        else
            handle_mouse_scroll(positive, mod_code);
    }

    KeyCode, ModCode convert_codes(u8 char, u64 lParam) {
        mod_code: ModCode;

        if lParam & 0x20000000         mod_code |= ModCode.Alt;
        if GetKeyState(VK_SHIFT) < 0   mod_code |= ModCode.Shift;
        if GetKeyState(VK_CONTROL) < 0 mod_code |= ModCode.Control;

        if char >= 'A' && char <= 'Z'
            return cast(KeyCode, char + 0x20), mod_code;

        if char >= '0' && char <= '9' {
            if mod_code & ModCode.Shift {
                mod_code &= ModCode.Alt | ModCode.Control;
                switch char {
                    case '0'; char = ')';
                    case '1'; char = '!';
                    case '2'; char = '@';
                    case '3'; char = '#';
                    case '4'; char = '$';
                    case '5'; char = '%';
                    case '6'; char = '^';
                    case '7'; char = '&';
                    case '8'; char = '*';
                    case '9'; char = '(';
                }
            }
            return cast(KeyCode, char), mod_code;
        }

        if char >= VK_F1 && char <= VK_F12
            return cast(KeyCode, char + 0x90), mod_code;

        switch char {
            case VK_CONTROL;    return KeyCode.Control, mod_code;
            case VK_SHIFT;      return KeyCode.Shift, mod_code;
            case VK_MENU;       return KeyCode.Alt, mod_code;
            case VK_UP;         return KeyCode.Up, mod_code;
            case VK_DOWN;       return KeyCode.Down, mod_code;
            case VK_LEFT;       return KeyCode.Left, mod_code;
            case VK_RIGHT;      return KeyCode.Right, mod_code;
            case VK_OEM_1;      return select_keycode(KeyCode.Semicolon, KeyCode.Colon, mod_code);
            case VK_OEM_PLUS;   return select_keycode(KeyCode.Equals, KeyCode.Plus, mod_code);
            case VK_OEM_COMMA;  return select_keycode(KeyCode.Comma, KeyCode.LessThan, mod_code);
            case VK_OEM_MINUS;  return select_keycode(KeyCode.Minus, KeyCode.Underscore, mod_code);
            case VK_OEM_PERIOD; return select_keycode(KeyCode.Period, KeyCode.GreaterThan, mod_code);
            case VK_OEM_2;      return select_keycode(KeyCode.ForwardSlash, KeyCode.Question, mod_code);
            case VK_OEM_3;      return select_keycode(KeyCode.Tick, KeyCode.Tilde, mod_code);
            case VK_OEM_4;      return select_keycode(KeyCode.OpenBracket, KeyCode.OpenBrace, mod_code);
            case VK_OEM_5;      return select_keycode(KeyCode.BackSlash, KeyCode.Pipe, mod_code);
            case VK_OEM_6;      return select_keycode(KeyCode.CloseBracket, KeyCode.CloseBrace, mod_code);
            case VK_OEM_7;      return select_keycode(KeyCode.Apostrophe, KeyCode.Quotation, mod_code);
            case VK_BACK;       return KeyCode.Backspace, mod_code;
            case VK_TAB;        return KeyCode.Tab, mod_code;
            case VK_RETURN;     return KeyCode.Enter, mod_code;
            case VK_SPACE;      return KeyCode.Space, mod_code;
            case VK_DELETE;     return KeyCode.Delete, mod_code;
            case VK_ESCAPE;     return KeyCode.Escape, mod_code;
        }

        return KeyCode.Unhandled, mod_code;
    }

    ModCode convert_mouse_modcode(u64 wParam) {
        mod := cast(MouseButtonMod, wParam);
        mod_code: ModCode;

        if mod & MouseButtonMod.MK_SHIFT   mod_code |= ModCode.Shift;
        if mod & MouseButtonMod.MK_CONTROL mod_code |= ModCode.Control;
        if GetKeyState(VK_MENU) < 0        mod_code |= ModCode.Alt;

        return mod_code;
    }
}
