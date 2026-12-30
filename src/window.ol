struct Window {
    handle: void*;
    window: u64;
    graphics_context: void*;
}

window: Window;

display_width: u32;
display_height: u32;

init_display() {
    #if os == OS.Linux {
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

        window_update_pipes: Array<int>[2];
        pipe(window_update_pipes.data);
        window_update_read_pipe = window_update_pipes[0];
        window_update_write_pipe = window_update_pipes[1];

        if window_update_read_pipe > xfd {
            fd_listen_count = window_update_read_pipe + 1;
        }
        else {
            fd_listen_count = xfd + 1;
        }
    }
    else #if os == OS.Windows {
        SetProcessDPIAware();
        display_width = GetSystemMetrics(0 /* SM_CXSCREEN */);
        display_height = GetSystemMetrics(1 /* SM_CYSCREEN */);
    }
}

create_window() {
    #if os == OS.Linux {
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
    else #if os == OS.Windows {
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
        ShowWindow(window.handle, WindowShow.SW_NORMAL);

        margins: MARGINS = {
            cxLeftWidth = -1;
            cxRightWidth = -1;
            cyTopHeight = -1;
            cyBottomHeight = -1;
        }
        DwmExtendFrameIntoClientArea(window.handle, &margins);
        transparency := cast(u8, clamp(settings.background_transparency, 0.0, 1.0) * 255);
        SetLayeredWindowAttributes(window.handle, 0x0, transparency, 2);
    }

    log("Opened window of size %x% with handle %\n", settings.window_width, settings.window_height, window.handle);
}

close_window() {
    #if os == OS.Linux {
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
    else #if os == OS.Windows {
        CloseWindow(window.handle);
    }

    log("Window % closed\n", window.handle);
}


// Poll new events from the window and dispatch the necessary event handlers
handle_inputs() {
    #if os == OS.Linux {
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
                buf: CArray<u8>[100];
                read(window_update_read_pipe, &buf, buf.length);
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
                    key_code, mod_code := convert_codes(keysym, event.xkey.state);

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
                    key_code, mod_code := convert_codes(keysym, event.xkey.state);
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
    else #if os == OS.Windows {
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
}

trigger_window_update() {
    #if os == OS.Linux {
        ping: u8 = 1;
        write(window_update_write_pipe, &ping, 1);
    }
    #if os == OS.Windows {
        SendNotifyMessageW(window.handle, MessageType.WM_USER, 0, 0);
    }
}

float, float get_cursor_position() {
    x, y: float;
    #if os == OS.Linux {
        root_x, root_y, win_x, win_y: s32;
        mask: u32;
        return_window: u64;
        XQueryPointer(window.handle, window.window, &return_window, &return_window, &root_x, &root_y, &win_x, &win_y, &mask);
        x, y = convert_coordinates(win_x, win_y);
    }
    else #if os == OS.Windows {
        point: POINT;
        GetCursorPos(&point);
        x, y = convert_coordinates(point.x, point.y);
    }

    return x, y;
}

#if os == OS.Linux {
    CLIPBOARD: s64;
}

#private

#if os == OS.Linux {
    UTF8_STRING: s64;
    TARGETS: s64;
    XSEL_DATA: s64;
    xfd: u64;
    xim: XIM*;
    xic: XIC*;
    window_update_read_pipe: int;
    window_update_write_pipe: int;
    fd_listen_count: int;

    XIMPreeditNothing: u64 = 0x0008; #const
    XIMStatusNothing: u64  = 0x0400; #const
    XBufferOverflow: s32   = -1; #const
    XLookupChars: s32      = 2; #const
    XLookupBoth: s32       = 4; #const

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
}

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

#if os == OS.Linux {
    #import X11

    KeyCode, ModCode convert_codes(u64 keysym, ModState mod) {
        mod_code := convert_modcode(mod);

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

    ModCode convert_modcode(ModState mod) {
        mod_code: ModCode;

        if mod & ModState.ShiftMask   mod_code |= ModCode.Shift;
        if mod & ModState.ControlMask mod_code |= ModCode.Control;
        if mod & ModState.Mod1Mask    mod_code |= ModCode.Alt;

        return mod_code;
    }
}
else #if os == OS.Windows {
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

    ignore_next_wm_char := false;
    pending_high_surrogate: u32 = 0;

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

KeyCode, ModCode select_keycode(KeyCode code, KeyCode shifted_code, ModCode mod_code) {
    if mod_code & ModCode.Shift
        return shifted_code, mod_code & (ModCode.Alt | ModCode.Control);

    return code, mod_code;
}
