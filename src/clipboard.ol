init_clipboard() {
    #if os == OS.Linux {
        if linux_window_backend == LinuxWindowBackend.Wayland {
            init_wayland_clipboard();
        }
    }
    else #if os == OS.Windows {
        AddClipboardFormatListener(window.handle);

        get_current_clipboard();
    }
}

enum ClipboardMode {
    Normal;
    Lines;
    Block;
}

struct Clipboard {
    mode: ClipboardMode;
    value: string;
    value_lines: u32;
}

clipboard: Clipboard;

save_string_to_clipboard(string value, ClipboardMode mode) {
    #if os == OS.Linux {
        if linux_window_backend == LinuxWindowBackend.Wayland {
            set_wayland_clipboard_selection();
        }
        else {
            XSetSelectionOwner(window.handle, CLIPBOARD, window.window, 0);
        }
    }
    else #if os == OS.Windows {
        success := OpenClipboard(window.handle);
        if success {
            EmptyClipboard();

            utf16_length: u64 = 0;
            read_index: u64 = 0;
            while read_index < value.length {
                codepoint, byte_length := decode_utf8(value, read_index);
                read_index += byte_length;
                if codepoint < 0x10000 {
                    utf16_length++;
                }
                else {
                    utf16_length += 2;
                }
            }

            value_handle := GlobalAlloc(0x42, (utf16_length + 1) * 2);
            if value_handle == null {
                log("Failed to allocate pointer for clipboard for '%'\n", value);
                CloseClipboard();
                return;
            }

            value_pointer: u16* = GlobalLock(value_handle);
            write_index: u64 = 0;
            read_index = 0;
            while read_index < value.length {
                codepoint, byte_length := decode_utf8(value, read_index);
                read_index += byte_length;
                if codepoint < 0x10000 {
                    value_pointer[write_index++] = cast(u16, codepoint);
                }
                else {
                    adjusted := codepoint - 0x10000;
                    value_pointer[write_index++] = cast(u16, 0xD800 | (adjusted >> 10));
                    value_pointer[write_index++] = cast(u16, 0xDC00 | (adjusted & 0x3FF));
                }
            }
            value_pointer[write_index] = 0;
            GlobalUnlock(value_handle);

            ignore_next_clipboard_event = true;
            SetClipboardData(ClipboardFormat.CF_UNICODETEXT, value_handle);

            CloseClipboard();
        }
    }

    set_clipboard(value, mode);
}

set_clipboard(string value, ClipboardMode mode = ClipboardMode.Normal) {
    line_count: u32 = 1;
    each i in value.length {
        if value[i] == '\n'
            line_count++;
    }

    clipboard = {
        mode = mode;
        value = value;
        value_lines = line_count;
    }
}

#if os == OS.Windows {
    ignore_next_clipboard_event := false;

    get_current_clipboard() {
        clipboard_string: string;

        success := false;
        retries := 5; #const
        i := 0;
        while !success && i++ < retries {
            success = OpenClipboard(window.handle);
            if !success Sleep(10);
        }

        if success {
            clipboard_handle := GetClipboardData(ClipboardFormat.CF_UNICODETEXT);
            if clipboard_handle {
                clipboard_pointer: u16* = GlobalLock(clipboard_handle);
                if clipboard_pointer {
                    utf8_length: u64 = 0;
                    read_index: u64 = 0;
                    utf8_scratch: CArray<u8>[4];
                    while clipboard_pointer[read_index] != 0 {
                        code_unit := cast(u32, clipboard_pointer[read_index++]);
                        codepoint := code_unit;
                        if code_unit >= 0xD800 && code_unit <= 0xDBFF {
                            next_unit := cast(u32, clipboard_pointer[read_index]);
                            if next_unit >= 0xDC00 && next_unit <= 0xDFFF {
                                read_index++;
                                codepoint = 0x10000 + ((code_unit - 0xD800) << 10) + (next_unit - 0xDC00);
                            }
                            else {
                                codepoint = UTF8_REPLACEMENT_CHARACTER;
                            }
                        }
                        else if code_unit >= 0xDC00 && code_unit <= 0xDFFF {
                            codepoint = UTF8_REPLACEMENT_CHARACTER;
                        }
                        utf8_length += encode_utf8(codepoint, &utf8_scratch);
                    }

                    if utf8_length > 0 {
                        clipboard_string = { length = utf8_length; data = allocate(utf8_length); }
                        write_index: u64 = 0;
                        read_index = 0;
                        while clipboard_pointer[read_index] != 0 {
                            code_unit := cast(u32, clipboard_pointer[read_index++]);
                            codepoint := code_unit;
                            if code_unit >= 0xD800 && code_unit <= 0xDBFF {
                                next_unit := cast(u32, clipboard_pointer[read_index]);
                                if next_unit >= 0xDC00 && next_unit <= 0xDFFF {
                                    read_index++;
                                    codepoint = 0x10000 + ((code_unit - 0xD800) << 10) + (next_unit - 0xDC00);
                                }
                                else {
                                    codepoint = UTF8_REPLACEMENT_CHARACTER;
                                }
                            }
                            else if code_unit >= 0xDC00 && code_unit <= 0xDFFF {
                                codepoint = UTF8_REPLACEMENT_CHARACTER;
                            }
                            write_index += encode_utf8(codepoint, clipboard_string.data + write_index);
                        }
                    }

                    set_clipboard(clipboard_string);
                }

                GlobalUnlock(clipboard_handle);
            }
            else {
                clipboard_handle = GetClipboardData(ClipboardFormat.CF_TEXT);
                if clipboard_handle {
                    clipboard_pointer := GlobalLock(clipboard_handle);
                    if clipboard_pointer {
                        clipboard_string = convert_c_string(clipboard_pointer);

                        allocate_strings(&clipboard_string);
                        set_clipboard(clipboard_string);
                    }

                    GlobalUnlock(clipboard_handle);
                }
            }

            CloseClipboard();
        }
    }
}
