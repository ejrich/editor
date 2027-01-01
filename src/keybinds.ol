keybinds_buffer: Buffer;
keybinds_window: BufferWindow;

load_keybinds() {
    keybinds_file_path = format_string("%/Documents/%/keybinds", allocate, home_directory, application_name);

    keybinds_buffer = {
        relative_path = keybinds_file_path;
        on_save = reload_keybinds;
    }
    keybinds_window.buffer = &keybinds_buffer;
    keybinds_window.is_static_window = true;

    load_keybinds_file();
}

load_keybinds_file() {
    found, keybinds_file := read_file(keybinds_file_path, allocate);

    free_buffer(&keybinds_buffer, false);
    keybinds_buffer = {
        line_count = 1;
        line_count_digits = 1;
        lines = allocate_line();
    }

    if !found {
        default_keybinds_file := temp_string(get_program_directory(), "/default_keybinds");
        found, keybinds_file = read_file(default_keybinds_file, allocate);
    }

    if found {
        add_text_to_end_of_buffer(&keybinds_buffer, keybinds_file, false);

        parse_keybinds_file(keybinds_file);
    }
    else {
        log("Unable to load keybinds file, couldn't load file '%' or default keybinds\n", keybinds_file_path);
    }

    write_keybinds();
}

reload_keybinds() {
    each lookup in keybind_lookup {
        lookup = 0;
    }

    load_keybinds_file();
}

write_keybinds() {
    opened, keybinds_file := open_file(keybinds_file_path, FileFlags.Create | FileFlags.Truncate);
    if !opened {
        log("Unable to write to keybinds file: '%'\n", keybinds_file_path);
        return;
    }

    each keybind, i in keybind_definitions {
        index := i + 1;
        mod: ModCode;
        code: KeyCode;
        each handler_index, j in keybind_lookup {
            if handler_index == index {
                mod = cast(ModCode, (j & 0xE00) >> 9);
                code = cast(KeyCode, j & 0x1FF);
                break;
            }
        }

        write_to_file(keybinds_file, "%=", keybind.name);

        if mod & ModCode.Shift
            write_to_file(keybinds_file, "Shift+");
        if mod & ModCode.Control
            write_to_file(keybinds_file, "Control+");
        if mod & ModCode.Alt
            write_to_file(keybinds_file, "Alt+");

        write_to_file(keybinds_file, "%\n", code);
    }

    close_file(keybinds_file);
}

bool handle_keybind_event(KeyCode code, ModCode mod, bool list_only = false) {
    if code == KeyCode.Unhandled return false;

    code_value := cast(int, code);
    mod_value := (cast(int, mod) << 9) | code_value;

    handler_index := keybind_lookup[mod_value];
    if handler_index == 0 {
        handler_index = keybind_lookup[code_value];
    }

    if handler_index > 0 {
        keybind := keybind_definitions[handler_index - 1];

        if list_only {
            if keybind.list {
                keybind.handler(mod);
            }
            return true;
        }

        result: bool;
        if keybind.no_repeat || key_command.repeats == 0 {
            keybind.handler(mod);
        }
        else {
            each i in key_command.repeats {
                keybind.handler(mod);
            }
        }
    }
    else if !list_only {
        workspace := get_workspace();
        found := false;
        each command in workspace.command_keybinds {
            if command.code == mod_value {
                queue_command_to_run(command.command);
                found = true;
            }
        }

        if !found {
            return false;
        }
    }

    if !list_only {
        reset_key_command();
        handle_post_movement_command();
    }

    return true;
}

reassign_keybind(KeyCode code, string keybind) {
    target: KeybindDefinition = { name = keybind; }
    definition_index := binary_search(keybind_definitions, target, compare_keybind_definition);
    if definition_index >= 0 {
        index := cast(int, definition_index + 1);
        // Determine if the keybind is already assigned
        each lookup in keybind_lookup {
            if lookup == index {
                lookup = 0;
                break;
            }
        }

        keybind_lookup[cast(int, code)] = index;
        write_keybinds();
        return;
    }

    log("Unable to reassign keybind '%', not found\n", keybind);
}

struct CommandKeybind {
    code: u32;
    command: string;
}

bool add_command_keybind(string keybind, string command, Workspace* workspace) {
    valid, lookup_index := parse_keybind_value(keybind);
    if !valid {
        return false;
    }

    command_keybind: CommandKeybind = {
        code = lookup_index;
        command = command;
    }
    array_insert(&workspace.command_keybinds, command_keybind, allocate, reallocate);

    return true;
}

#private

parse_keybinds_file(string keybinds_file) {
    i: u32;
    line := 1;
    while i < keybinds_file.length {
        success, name, value := parse_settings_line(keybinds_file, &i);

        if !success {
            if name.length
                log("Unable to parse keybind at line %, keybind name = %\n", line, name);
        }
        else if name.length > 0 && value.length > 0 {
            target: KeybindDefinition = { name = name; }
            definition_index := binary_search(keybind_definitions, target, compare_keybind_definition);
            if definition_index < 0 {
                log("Invalid keybind name % at line %\n", name, line);
                continue;
            }
            handler_index := cast(int, definition_index + 1);

            if value == "Unhandled" {
                line++;
                i++;
                continue;
            }

            valid, lookup_index := parse_keybind_value(value);

            if valid {
                keybind_lookup[lookup_index] = handler_index;
            }
            else {
                log("Invalid key code for keybind % at line %, value is '%'\n", name, line, value);
            }
        }

        line++;
        i++;
    }

    free_allocation(keybinds_file.data);
}

bool, u32 parse_keybind_value(string value) {
    mod: ModCode;
    start := 0;
    each i in value.length {
        if value[i] == '+' {
            mod_string: string = {
                length = i - start;
                data = value.data + start;
            }

            valid, code := get_enum_value<ModCode>(mod_string);
            if valid
                mod |= code;
            else
                return false, 0;

            start = i + 1;
        }
    }

    value.length -= start;
    value.data = value.data + start;
    valid, code := get_enum_value<KeyCode>(value);
    if !valid || code == KeyCode.Unhandled {
        return false, 0;
    }

    return true, (cast(u32, mod) << 9) | cast(u32, code);
}

interface KeybindHandler(ModCode mod)

struct KeybindDefinition {
    name: string;
    handler: KeybindHandler;
    no_repeat: bool;
    list: bool;
}

keybind_definitions: Array<KeybindDefinition>;
keybind_lookup: Array<int>[0xF24];

keybinds_file_path: string;

int compare_keybind_definition(KeybindDefinition a, KeybindDefinition b) {
    return string_compare(a.name, b.name);
}

assign_keybind(KeyCode code, KeybindHandler handler) {
    each definition, i in keybind_definitions {
        if definition.handler == handler {
            keybind_lookup[cast(int, code)] = i + 1;
            return;
        }
    }

    log("Unable to assign keybind to code '%'\n", code);
}
