#import "parse.ol"

// Commands should be specified with the following attributes: [command, {command text}]
// The commands should return 'string, bool':
// - string: The result from the command
// - bool: Whether the string was allocated or not

[command, e]
string, bool open_file_command(string path) {
    edit_mode = EditMode.Normal;
    opened := open_file_buffer(path, true) != null;

    if !opened {
        command_result := format_string("Unable to open file \"%\"", allocate, path);
        return command_result, true;
    }

    return empty_string, false;
}

[command, w]
string, bool save_current_buffer() {
    buffer_window, buffer := get_current_window_and_buffer();
    if buffer == null return empty_string, false;

    if buffer.read_only {
        return "Unable to save read only buffer", false;
    }

    if buffer.is_scratch {
        return "Scratch buffer cannot be saved", false;
    }

    success, lines, bytes, file := save_buffer(buffer);
    if !success {
        error_result := format_string("Unable to open file \"%\" to write", allocate, file);
        return error_result, true;
    }

    if string_is_empty(file) {
        return empty_string, true;
    }

    command_result := format_string("\"%\" % lines and % bytes written", allocate, file, lines, bytes);
    return command_result, true;
}

[command, cb, close]
string, bool close_buffer_command() {
    if close_diff_view() return empty_string, false;

    close_current_buffer();
    return empty_string, false;
}

[command, diff]
string, bool open_diff_command() {
    return open_diff_for_current_buffer();
}

[command, wa]
string, bool save_all_buffers() {
    workspace := get_workspace();
    buffer := workspace.scratch_buffer.next;
    while buffer {
        if !buffer.closed {
            save_buffer(buffer);
        }
        buffer = buffer.next;
    }

    return empty_string, false;
}

[command, ws]
string, bool change_workspace(string path) {
    result := open_workspace(path, true);
    switch result {
        case OpenWorkspaceResult.InvalidDirectory; {
            result_string := format_string("Unable to open workspace: '%' is not a directory", allocate, path);
            return result_string, true;
        }
        case OpenWorkspaceResult.OpenBuffersInCurrent;
            return "Unable to open workspace: Current workspace has unsaved buffers", false;
    }

    return empty_string, false;
}

[command, wn]
string, bool new_workspace(string path) {
    // Open a new workspace with the given path
    result := open_workspace(path, false);
    switch result {
        case OpenWorkspaceResult.InvalidDirectory; {
            result_string := format_string("Unable to open workspace: '%' is not a directory", allocate, path);
            return result_string, true;
        }
        case OpenWorkspaceResult.MaxWorkspacesActive;
            return "Unable to open new workspace: None available", false;
    }

    return empty_string, false;
}

[command, wc]
string, bool close_current_workspace() {
    // Close the current workspace and switch to the next
    result := close_current_workspace(true);

    switch result {
        case CloseWorkspaceResult.OpenBuffersInCurrent;
            return "Unable to close workspace: current workspace has unsaved buffers", false;
        case CloseWorkspaceResult.NoWorkspacesActive;
            return "Unable to close workspace: no other active workspaces", false;
    }

    return empty_string, false;
}

[command, reload]
string, bool reload_file() {
    buffer_window, buffer := get_current_window_and_buffer();
    if buffer != null && !buffer.is_scratch {
        open_file_buffer(buffer.relative_path, false, true);

        command_result := format_string("Reloaded file \"%\"", allocate, buffer.relative_path);
        return command_result, true;
    }

    return empty_string, false;
}

[command, reload_all]
string, bool reload_all_files() {
    workspace := get_workspace();

    buffer := workspace.scratch_buffer.next;
    while buffer {
        if !buffer.closed {
            get_or_open_file_buffer(workspace, buffer.relative_path, buffer.relative_path, false, true);
        }
        buffer = buffer.next;
    }

    return "Reloaded all files", false;
}

[command, reload_settings]
string, bool reload_configurations() {
    load_settings_file();
    reload_keybinds();
    reload_workspace();

    return "Settings reloaded", false;
}

[command, settings]
string, bool open_settings_buffer() {
    workspace := get_workspace();

    editor_window: EditorWindow*;
    switch workspace.current_window {
        case SelectedWindow.Left; {
            editor_window = &workspace.left_window;
        }
        case SelectedWindow.Right; {
            editor_window = &workspace.right_window;
        }
    }

    if editor_window.buffer_window != null && editor_window.buffer_window.is_static_window {
        editor_window.buffer_window = editor_window.buffer_window.next;
    }

    settings_window.next = editor_window.buffer_window;
    editor_window.buffer_window = &settings_window;

    workspace.bottom_window_selected = false;
    return empty_string, false;
}

[command, keybinds]
string, bool open_keybinds_buffer() {
    workspace := get_workspace();

    editor_window: EditorWindow*;
    switch workspace.current_window {
        case SelectedWindow.Left; {
            editor_window = &workspace.left_window;
        }
        case SelectedWindow.Right; {
            editor_window = &workspace.right_window;
        }
    }

    if editor_window.buffer_window != null && editor_window.buffer_window.is_static_window {
        editor_window.buffer_window = editor_window.buffer_window.next;
    }

    keybinds_window.next = editor_window.buffer_window;
    editor_window.buffer_window = &keybinds_window;

    workspace.bottom_window_selected = false;
    return empty_string, false;
}

[command, hex]
string, bool toggle_hex_view() {
    if is_diff_view_displayed() return empty_string, false;

    edit_mode = EditMode.Normal;
    workspace := get_workspace();

    buffer_window: BufferWindow*;
    switch workspace.current_window {
        case SelectedWindow.Left;
            buffer_window = workspace.left_window.buffer_window;
        case SelectedWindow.Right;
            buffer_window = workspace.right_window.buffer_window;
    }


    buffer := get_buffer_from_window(buffer_window);
    if buffer == null return empty_string, false;

    buffer.hex_view = !buffer.hex_view;
    if buffer.hex_view {
        buffer_window.start_line = 0;
        buffer_window.line = 0;
        buffer_window.cursor = 0;
        buffer_window.start_byte = 0;
    }
    else {
        adjust_start_line(buffer_window);
    }

    return empty_string, false;
}

[command, pwd]
string, bool print_working_directory() {
    workspace := get_workspace();
    directory := workspace.directory;
    allocate_strings(&directory);
    return directory, true;
}

[command, agent]
string, bool open_agent_window_command() {
    workspace := get_workspace();

    editor_window: EditorWindow*;
    switch workspace.current_window {
        case SelectedWindow.Left; {
            editor_window = &workspace.left_window;
        }
        case SelectedWindow.Right; {
            editor_window = &workspace.right_window;
        }
    }

    if editor_window.buffer_window != &workspace.agent_data.buffer_window {
        if editor_window.buffer_window != null && editor_window.buffer_window.is_static_window {
            editor_window.buffer_window = editor_window.buffer_window.next;
        }

        workspace.agent_data.buffer_window.next = editor_window.buffer_window;
        editor_window.buffer_window = &workspace.agent_data.buffer_window;
    }

    return empty_string, false;
}

[command, scratch]
string, bool open_scratch_buffer() {
    workspace := get_workspace();
    open_buffer_window(workspace, &workspace.scratch_buffer);
    return empty_string, false;
}

[command, models]
string, bool open_models_list_command() {
    if !models_loaded {
        return "Loading models", false;
    }

    workspace := get_workspace();
    if is_agent_request_in_progress(workspace) {
        return "Unable to switch models while a request is in progress", false;
    }

    open_models_list();
    return empty_string, false;
}

[command, cancel_agent]
string, bool cancel_agent_command() {
    workspace := get_workspace();

    switch workspace.agent_data.status {
        case AgentStatus.Pending;
        case AgentStatus.Thinking;
        case AgentStatus.ThinkingComplete;
        case AgentStatus.Outputting;
        case AgentStatus.FunctionCall; {
            workspace.agent_data.status = AgentStatus.Cancelled;
        }
    }

    return empty_string, false;
}

[command, thinking]
string, bool toggle_thinking_command() {
    workspace := get_workspace();

    if workspace.agent_data.display_thinking {
        line_number := workspace.agent_data.buffer_window.line;
        line := get_buffer_line(&workspace.agent_data.buffer, workspace.agent_data.buffer_window.line);

        while line.next != null && line.flags == BufferLineFlags.Thinking {
            line_number++;
            line = line.next;
        }

        workspace.agent_data.buffer_window.start_line = 0;
        workspace.agent_data.buffer_window.line = line_number;
    }

    workspace.agent_data.display_thinking = !workspace.agent_data.display_thinking;
    adjust_start_line(&workspace.agent_data.buffer_window, workspace, !workspace.agent_data.display_thinking);

    return empty_string, false;
}

[command, clear]
string, bool clear_agent_command() {
    workspace := get_workspace();
    if is_agent_request_in_progress(workspace) {
        return "Unable to clear agent while a request is in progress", false;
    }

    reset_agent_data(workspace);
    return empty_string, false;
}

[command, sessions]
string, bool open_sessions_list_command() {
    workspace := get_workspace();
    if is_agent_request_in_progress(workspace) {
        return "Unable to switch sessions while a request is in progress", false;
    }

    open_sessions_list();
    return empty_string, false;
}

[command, align_enum]
string, bool align_enum_command() {
    buffer_window, buffer := get_current_window_and_buffer();
    if buffer_window == null || buffer == null || buffer.hex_view {
        return empty_string, false;
    }

    if buffer.read_only {
        return "Unable to align enum in read only buffer", false;
    }

    if edit_mode != EditMode.Visual && edit_mode != EditMode.VisualLine && edit_mode != EditMode.VisualBlock {
        return "No lines selected", false;
    }

    if buffer.line_count == 0 {
        edit_mode = EditMode.Normal;
        return empty_string, false;
    }

    start_line, end_line := get_visual_start_and_end_lines(buffer_window);
    start_line = clamp(start_line, 0, buffer.line_count - 1);
    end_line = clamp(end_line, 0, buffer.line_count - 1);
    if start_line < buffer.write_start_line {
        edit_mode = EditMode.Normal;
        return empty_string, false;
    }

    align_enum_values(buffer_window, buffer, start_line, end_line);
    edit_mode = EditMode.Normal;
    return empty_string, false;
}

start_command_mode() {
    clear_buffer(CommandMode.Command);
}

start_search_mode() {
    clear_buffer(CommandMode.Search);
}

start_replace_mode() {
    clear_buffer(CommandMode.FindAndReplace);
}

start_list_command_mode(string initial_value) {
    clear_buffer(CommandMode.List, initial_value);
}

start_commit_mode() {
    clear_buffer(CommandMode.Commit);
}

exit_command_mode() {
    current_command_mode = CommandMode.None;
}

show_current_search_result() {
    command_prompt_buffer.result = CommandResult.SearchResult;
}

set_command_result(string result_string, bool free_result_string) {
    if command_prompt_buffer.free_result_string && command_prompt_buffer.result_string.data != null {
        free_allocation(command_prompt_buffer.result_string.data);
    }

    command_prompt_buffer.result = CommandResult.Success;
    command_prompt_buffer.result_string = result_string;
    command_prompt_buffer.free_result_string = free_result_string;
}

draw_command(bool draw_cursor = true) {
    background_color: Vector4;
    x := -1.0;
    y := 1.0 - global_font_config.first_line_offset - global_font_config.line_height * (global_font_config.max_lines_without_bottom_window + 1);
    switch command_prompt_buffer.result {
        case CommandResult.None; {
            start, value: string;
            display_command := false;
            switch current_command_mode {
                case CommandMode.Command;
                    start = ":";
                case CommandMode.Search;
                    start = "Search:";
                case CommandMode.FindAndReplace;
                    start = "Replace:";
                case CommandMode.FindAndReplaceConfirm;
                    start = "Confirm Replacement:";
                case CommandMode.List;
                    display_command = true;
                case CommandMode.Commit;
                    start = "Commit Message:";
            }

            if start.length > 0 || display_command {
                render_text(start, settings.font_size, x, y, appearance.font_color, background_color);
                x += start.length * global_font_config.quad_advance;

                buffer_string, _ := get_buffer_string();
                render_line_with_cursor(buffer_string, x, y, command_prompt_buffer.cursor, 1.0, render_cursor = draw_cursor);
            }
        }
        case CommandResult.Success; {
            render_text(command_prompt_buffer.result_string, settings.font_size, x, y, appearance.font_color, background_color);
        }
        case CommandResult.IncorrectArgumentCount; {
            render_text(settings.font_size, x, y, appearance.font_color, background_color, "Incorrect argument count for command '%'", get_command());
        }
        case CommandResult.IncorrectArgumentTypes; {
            render_text(settings.font_size, x, y, appearance.font_color, background_color, "Incorrect arguments for command '%'", get_command());
        }
        case CommandResult.CommandNotFound; {
            render_text(settings.font_size, x, y, appearance.font_color, background_color, "Command '%' not found", get_command());
        }
        case CommandResult.SearchResult; {
            render_text(settings.font_size, x, y, appearance.font_color, background_color, "/%", get_current_search());
        }
    }
}

move_command_cursor(bool append, bool boundary) {
    buffer_string, _ := get_buffer_string();
    if boundary {
        if append {
            command_prompt_buffer.cursor = buffer_string.length;
        }
        else {
            command_prompt_buffer.cursor = 0;
        }
    }
    else if append {
        command_prompt_buffer.cursor = utf8_next_char(buffer_string, cast(u32, command_prompt_buffer.cursor));
    }

    command_prompt_buffer.cursor = clamp(command_prompt_buffer.cursor, 0, buffer_string.length);
}

bool handle_command_press(PressState state, KeyCode code, ModCode mod, string char) {
    if current_command_mode == CommandMode.None return false;

    if current_command_mode == CommandMode.FindAndReplaceConfirm {
        switch code {
            case KeyCode.Escape;
            case KeyCode.Backspace;
            case KeyCode.Delete;
            case KeyCode.Q; {
                end_replace();
            }
            case KeyCode.A; {
                replace_value_in_buffer();
                while find_next_value_in_buffer() {
                    replace_value_in_buffer();
                }
                end_replace();
            }
            case KeyCode.N; {
                find_and_replace_data.cursor += find_and_replace_data.value.length;
                if !find_next_value_in_buffer() {
                    end_replace();
                }
            }
            case KeyCode.Y; {
                replace_value_in_buffer();
                if !find_next_value_in_buffer() {
                    end_replace();
                }
            }
        }
    }
    else {
        update_list := current_command_mode == CommandMode.List;

        switch code {
            case KeyCode.Escape; {
                switch current_command_mode {
                    case CommandMode.List; {
                        update_list = false;
                        enter_list_browse_mode();
                    }
                    default;
                        current_command_mode = CommandMode.None;
                }
            }
            case KeyCode.Backspace; {
                set_buffer_value();
                if command_prompt_buffer.length > 0 {
                    if command_prompt_buffer.cursor > 0 {
                        buffer_string: string = { length = command_prompt_buffer.length; data = command_prompt_buffer.buffer.data; }
                        new_cursor := utf8_prev_char(buffer_string, cast(u32, command_prompt_buffer.cursor));
                        delete_length := command_prompt_buffer.cursor - new_cursor;
                        if command_prompt_buffer.cursor < command_prompt_buffer.length {
                            memory_copy(command_prompt_buffer.buffer.data + new_cursor, command_prompt_buffer.buffer.data + command_prompt_buffer.cursor, command_prompt_buffer.length - command_prompt_buffer.cursor);
                        }

                        command_prompt_buffer.cursor = new_cursor;
                        command_prompt_buffer.length -= delete_length;
                    }
                    else {
                        update_list = false;
                    }
                }
                else {
                    update_list = false;
                    if current_command_mode != CommandMode.List {
                        current_command_mode = CommandMode.None;
                    }
                }
            }
            case KeyCode.Delete; {
                set_buffer_value();
                if command_prompt_buffer.length > 0 {
                    if command_prompt_buffer.cursor < command_prompt_buffer.length {
                        buffer_string: string = { length = command_prompt_buffer.length; data = command_prompt_buffer.buffer.data; }
                        next_cursor := utf8_next_char(buffer_string, cast(u32, command_prompt_buffer.cursor));
                        delete_length := next_cursor - command_prompt_buffer.cursor;
                        if next_cursor < command_prompt_buffer.length {
                            memory_copy(command_prompt_buffer.buffer.data + command_prompt_buffer.cursor, command_prompt_buffer.buffer.data + next_cursor, command_prompt_buffer.length - next_cursor);
                        }
                        command_prompt_buffer.length -= delete_length;
                    }
                    else {
                        update_list = false;
                    }
                }
                else {
                    update_list = false;
                    if current_command_mode != CommandMode.List {
                        current_command_mode = CommandMode.None;
                    }
                }
            }
            case KeyCode.Up; {
                buffer_string: string = { length = command_prompt_buffer.length; data = command_prompt_buffer.buffer.data; }
                switch current_command_mode {
                    case CommandMode.Command;
                        find_previous_string(buffer_string, false, command_strings, &command_index);
                    case CommandMode.Search;
                        find_previous_string(buffer_string, false, searches, &search_index);
                    case CommandMode.FindAndReplace;
                        find_previous_string(buffer_string, false, replacements, &replacement_index);
                }
                update_list = false;
            }
            case KeyCode.Down; {
                buffer_string: string = { length = command_prompt_buffer.length; data = command_prompt_buffer.buffer.data; }
                switch current_command_mode {
                    case CommandMode.Command;
                        find_previous_string(buffer_string, true, command_strings, &command_index);
                    case CommandMode.Search;
                        find_previous_string(buffer_string, true, searches, &search_index);
                    case CommandMode.FindAndReplace;
                        find_previous_string(buffer_string, true, replacements, &replacement_index);
                }
                update_list = false;
            }
            case KeyCode.Left; {
                buffer_string, _ := get_buffer_string();
                command_prompt_buffer.cursor = utf8_prev_char(buffer_string, cast(u32, command_prompt_buffer.cursor));
                update_list = false;
            }
            case KeyCode.Right; {
                buffer_string, _ := get_buffer_string();
                command_prompt_buffer.cursor = utf8_next_char(buffer_string, cast(u32, command_prompt_buffer.cursor));
                update_list = false;
            }
            case KeyCode.Enter; {
                buffer_string, allocated := get_buffer_string();
                switch current_command_mode {
                    case CommandMode.Command;
                        call_command(buffer_string, allocated);
                    case CommandMode.Search;
                        set_search(buffer_string, allocated);
                    case CommandMode.FindAndReplace;
                        find_and_replace(buffer_string, allocated);
                    case CommandMode.List;
                        select_list_entry();
                    case CommandMode.Commit;
                        if !string_is_empty(buffer_string) {
                            source_control_commit(buffer_string);
                            current_command_mode = CommandMode.None;
                            command_prompt_buffer.result = CommandResult.Success;
                        }
                }
                update_list = false;
            }
            case KeyCode.Tab; {
                autocomplete_command();
            }
            default; {
                set_buffer_value();
                if (mod & ModCode.Control) != ModCode.Control && char.length > 0 && command_prompt_buffer.length + char.length < command_prompt_buffer_length {
                    if command_prompt_buffer.length == command_prompt_buffer.cursor {
                        memory_copy(command_prompt_buffer.buffer.data + command_prompt_buffer.length, char.data, char.length);
                    }
                    else {
                        each i in command_prompt_buffer.length - command_prompt_buffer.cursor {
                            index := command_prompt_buffer.length - i - 1;
                            command_prompt_buffer.buffer[index + char.length] = command_prompt_buffer.buffer[index];
                        }
                        memory_copy(command_prompt_buffer.buffer.data + command_prompt_buffer.cursor, char.data, char.length);
                    }

                    command_prompt_buffer.length += char.length;
                    command_prompt_buffer.cursor += char.length;
                }
                else {
                    update_list = false;
                }
            }
        }

        if update_list {
            buffer_string, _ := get_buffer_string();
            filter_list(buffer_string);
        }
    }

    return true;
}

autocomplete_command() {
    buffer_string, _ := get_buffer_string();

    // Remove initial padding
    name_start := 0;
    while name_start < buffer_string.length {
        if buffer_string[name_start] != ' ' {
            break;
        }
        name_start++;
    }

    // Get the end of the command name
    name_end := name_start;
    while name_end < buffer_string.length {
        if buffer_string[name_end] == ' ' {
            break;
        }
        name_end++;
    }

    name: string = { length = name_end - name_start; data = buffer_string.data + name_start; }

    if name.length == 0 return;

    // Handle command autocomplete
    if name_end == buffer_string.length || name_end >= command_prompt_buffer.cursor {
        candidate := empty_string;
        low: s64 = 0;
        high: s64 = commands.length;
        while low < high {
            middle := low + (high - low) / 2;
            if string_compare(commands[middle].name, name) < 0 {
                low = middle + 1;
            }
            else {
                high = middle;
            }
        }

        if low < commands.length && starts_with(commands[low].name, name) {
            first_match := low;
            upper_low := first_match;
            upper_high: s64 = commands.length - 1;
            while upper_low < upper_high {
                middle := upper_low + (upper_high - upper_low + 1) / 2;
                if starts_with(commands[middle].name, name) {
                    upper_low = middle;
                }
                else {
                    upper_high = middle - 1;
                }
            }

            first_name := commands[first_match].name;
            last_name := commands[upper_low].name;
            candidate = first_name;
            if first_match != upper_low {
                common_length := first_name.length;
                if last_name.length < common_length {
                    common_length = last_name.length;
                }
                candidate.length = common_length;
                if name.length < common_length {
                    each i in name.length..common_length - 1 {
                        if first_name[i] != last_name[i] {
                            candidate.length = i;
                            break;
                        }
                    }
                }
            }
        }

        if candidate.length {
            command_index = -1;
            copy_length := clamp(candidate.length, 0, command_prompt_buffer_length);
            memory_copy(command_prompt_buffer.buffer.data, candidate.data, copy_length);
            command_prompt_buffer.length = copy_length;
            command_prompt_buffer.cursor = copy_length;
        }
        return;
    }

    // Find the current argument under the cursor
    i := name_end + 1;
    while i < buffer_string.length {
        char := buffer_string[i++];
        if char != ' ' {
            arg_start := i - 1;
            value_start := i - 1;
            arg_end := i;
            value_end := i;

            end_char := ' ';
            if char == '\"' {
                value_start++;
                end_char = '\"';
            }

            has_cursor := command_prompt_buffer.cursor == arg_start;
            while i < buffer_string.length {
                if command_prompt_buffer.cursor == i {
                    has_cursor = true;
                }

                is_end_char := buffer_string[i] == end_char;

                if is_end_char {
                    if end_char == '\"' {
                        arg_end++;
                    }
                    break;
                }

                i++;
                arg_end++;
                value_end++;
            }

            if i == buffer_string.length && i == command_prompt_buffer.cursor {
                has_cursor = true;
            }

            if has_cursor {
                argument: string = { length = value_end - value_start; data = buffer_string.data + value_start; }

                path: string = { length = 0; data = argument.data; }
                slash_index := argument.length - 1;
                while slash_index >= 0 {
                    if argument[slash_index] == '/' {
                        path.length = slash_index + 1;
                        break;
                    }

                    slash_index--;
                }

                // There's nothing to search for if the argument ends with /
                if path.length == argument.length return;

                candidate := empty_string;
                iterator: DirectoryIterator;

                #if os == OS.Windows {
                    search_string := temp_string(argument, "*");
                    if !start_directory_search(&iterator, search_string, false) {
                        return;
                    }
                }
                #if os == OS.Linux {
                    query: string = { length = argument.length - path.length; data = argument.data + path.length; }

                    null_terminated_path := temp_string(path);
                    if !start_directory_search(&iterator, null_terminated_path) {
                        return;
                    }
                }

                file_name: string;
                is_directory: bool;

                while get_next_directory_entry(&iterator, &file_name, &is_directory) {
                    #if os == OS.Linux {
                        if !starts_with(file_name, query) continue;
                    }

                    if file_name == "." || file_name == ".." continue;

                    if candidate.length {
                        if candidate.length > file_name.length {
                            candidate.length = file_name.length;
                        }

                        each j in argument.length - path.length..candidate.length - 1 {
                            if candidate[j] != file_name[j] {
                                candidate.length = j;
                                break;
                            }
                        }
                    }
                    else if is_directory {
                        candidate = temp_string(file_name, "/");
                    }
                    else {
                        candidate = temp_string(file_name);
                    }
                }

                if candidate.length {
                    full_path := temp_string(path, candidate);
                    length := full_path.length;

                    escape := string_contains(full_path, " ");
                    if escape length += 2;

                    prefix: string = { length = arg_start - name_start; data = buffer_string.data + name_start; }
                    suffix: string = { length = buffer_string.length - arg_end; data = buffer_string.data + arg_end; }

                    new_command: string;
                    if escape {
                        new_command = temp_string(prefix, "\"", full_path, "\"", suffix);
                    }
                    else {
                        new_command = temp_string(prefix, full_path, suffix);
                    }

                    command_index = -1;
                    copy_length := clamp(new_command.length, 0, command_prompt_buffer_length);
                    memory_copy(command_prompt_buffer.buffer.data, new_command.data, copy_length);
                    command_prompt_buffer.length = copy_length;
                    command_prompt_buffer.cursor = clamp(prefix.length + length, 0, copy_length);
                }
                return;
            }

            i++;
        }
    }
}

call_command(string command, bool allocated) {
    defer {
        if current_command_mode == CommandMode.Command {
            current_command_mode = CommandMode.None;
        }
        else {
            command_prompt_buffer.result = CommandResult.None;
        }
    }

    // Remove initial padding
    name_start := 0;
    while name_start < command.length {
        if command[name_start] != ' ' {
            break;
        }
        name_start++;
    }

    // Get the end of the command name
    name_end := name_start;
    while name_end < command.length {
        if command[name_end] == ' ' {
            break;
        }
        name_end++;
    }

    name: string = { length = name_end - name_start; data = command.data + name_start; }

    if name.length == 0 return;

    // Save the command in history
    if !allocated {
        allocate_strings(&command);
        array_insert(&command_strings, command, allocate, reallocate);
    }

    // Parse the command arguments
    i := name_end + 1;
    argument_count := 0;
    while i < command.length {
        char := command[i++];
        if char != ' ' {
            argument_count++;

            end_char := ' ';
            if char == '\"' {
                end_char = '\"';
            }

            while i < command.length && command[i++] != end_char {}
        }
    }

    arguments: Array<string>[argument_count];
    if argument_count {
        i = name_end + 1;
        current_argument := 0;
        while i < command.length {
            char := command[i++];
            if char != ' ' {
                arg_start := i - 1;
                arg_end := i;

                end_char := ' ';
                if char == '\"' {
                    arg_start++;
                    end_char = '\"';
                }

                while i < command.length && command[i++] != end_char {
                    arg_end++;
                }

                arguments[current_argument++] = { length = arg_end - arg_start; data = command.data + arg_start; }
            }
        }
    }

    // If the command is just a number, go to that line
    if argument_count == 0 {
        success, value := try_parse_u32(name);
        if success {
            go_to_line(value);
            command_prompt_buffer.result = CommandResult.None;
            return;
        }
    }

    // Attempt to find the function and then call it
    target_command: CommandDefinition = { name = name; }
    matched_command_index := binary_search(commands, target_command, compare_command_definition);
    if matched_command_index >= 0 {
        command_prompt_buffer.result, command_prompt_buffer.result_string, command_prompt_buffer.free_result_string = commands[matched_command_index].handler(arguments);
        return;
    }

    command_prompt_buffer.result = CommandResult.CommandNotFound;
}

int compare_command_definition(CommandDefinition a, CommandDefinition b) {
    return string_compare(a.name, b.name);
}

set_search(string value, bool allocated) {
    defer current_command_mode = CommandMode.None;

    if allocated {
        current_search_index = search_index;
    }
    else {
        allocate_strings(&value);
        array_insert(&searches, value, allocate, reallocate);
        current_search_index = searches.length - 1;
    }

    find_value_in_buffer(value, true);
    command_prompt_buffer.result = CommandResult.SearchResult;
}

find_and_replace(string value, bool allocated) {
    if value.length == 0 {
        current_command_mode = CommandMode.None;
        return;
    }

    find_string_buffer: Array<u8>[value.length];
    find_string: string = { data = find_string_buffer.data; }
    escape := false;
    i := 0;
    while i < value.length {
        char := value[i++];
        if escape {
            escaped_char: u8;
            switch char {
                case 'n';  escaped_char = '\n';
                case 't';  escaped_char = '\t';
                case '\\'; escaped_char = '\\';
                case '/';  escaped_char = '/';
                default;   escaped_char = char;
            }
            find_string_buffer[find_string.length++] = escaped_char;
            escape = false;
        }
        else if char == '\\' {
            escape = true;
        }
        else if char == '/' {
            break;
        }
        else {
            find_string_buffer[find_string.length++] = char;
        }
    }

    if find_string.length == 0 {
        current_command_mode = CommandMode.None;
        return;
    }

    if !allocated {
        allocate_strings(&value);
        array_insert(&replacements, value, allocate, reallocate);
    }

    replace_string_buffer: Array<u8>[value.length - i];
    replace_string: string = { data = replace_string_buffer.data; }
    escape = false;
    while i < value.length {
        char := value[i++];
        if escape {
            escaped_char: u8;
            switch char {
                case 'n';  escaped_char = '\n';
                case 't';  escaped_char = '\t';
                case '\\'; escaped_char = '\\';
                case '/';  escaped_char = '/';
                default;   escaped_char = char;
            }
            replace_string_buffer[replace_string.length++] = escaped_char;
            escape = false;
        }
        else if char == '\\' {
            escape = true;
        }
        else if char == '/' {
            break;
        }
        else {
            replace_string_buffer[replace_string.length++] = char;
        }
    }

    options: FindAndReplaceOptions;
    while i < value.length {
        char := value[i++];
        switch char {
            case 'c';
            case 'C';
                options |= FindAndReplaceOptions.Confirm;
        }
    }

    if begin_replace_value_in_buffer(find_string, replace_string) {
        if options & FindAndReplaceOptions.Confirm {
            if find_next_value_in_buffer() {
                edit_mode = EditMode.Normal;
                allocate_strings(&find_and_replace_data.value, &find_and_replace_data.new_value);
                current_command_mode = CommandMode.FindAndReplaceConfirm;
                return;
            }
            else {
                end_replace(false);
            }
        }
        else {
            while find_next_value_in_buffer(false) {
                replace_value_in_buffer();
            }
            end_replace(false);
        }
    }

    current_command_mode = CommandMode.None;
}

end_replace(bool free = true) {
    if free free_allocation(find_and_replace_data.value.data);

    current_command_mode = CommandMode.None;
    edit_mode = EditMode.Normal;
    adjust_start_line(find_and_replace_data.buffer_window);
}

enum CommandResult {
    None;
    Success;
    IncorrectArgumentCount;
    IncorrectArgumentTypes;
    CommandNotFound;
    SearchResult;
}

enum CommandMode {
    None;
    Command;
    Search;
    FindAndReplace;
    FindAndReplaceConfirm;
    List;
    Commit;
}

current_command_mode: CommandMode;

string get_current_search() {
    if searches.length == 0 return empty_string;

    return searches[current_search_index];
}

#private

interface CommandResult, string, bool ConsoleCommand(Array<string> args)

struct CommandDefinition {
    name: string;
    handler: ConsoleCommand;
}

commands: Array<CommandDefinition>;

command_prompt_buffer_length := 200; #const
struct CommandPromptBuffer {
    length: int;
    cursor: int;
    buffer: Array<u8>[command_prompt_buffer_length];
    result: CommandResult;
    result_string: string;
    free_result_string: bool;
}

command_prompt_buffer: CommandPromptBuffer;

clear_buffer(CommandMode mode, string new_value = empty_string) {
    current_command_mode = mode;
    command_index = -1;
    search_index = -1;
    if command_prompt_buffer.free_result_string {
        free_allocation(command_prompt_buffer.result_string.data);
    }

    clear_memory(command_prompt_buffer.buffer.data, command_prompt_buffer_length);
    command_prompt_buffer = { length = 0; cursor = 0; result = CommandResult.None; result_string = empty_string; free_result_string = false; }

    if mode != CommandMode.Command {
        switch edit_mode {
            case EditMode.Visual;
            case EditMode.VisualLine;
            case EditMode.VisualBlock; {
                selection := get_selected_text();
                selection_length := clamp(selection.length, 0, command_prompt_buffer_length);
                memory_copy(command_prompt_buffer.buffer.data, selection.data, selection_length);
                command_prompt_buffer = { length = selection_length; cursor = selection_length; }
                return;
            }
        }
    }

    if new_value.length {
        new_value.length = clamp(new_value.length, 0, command_prompt_buffer_length);
        memory_copy(command_prompt_buffer.buffer.data, new_value.data, new_value.length);
        command_prompt_buffer.length = new_value.length;
        command_prompt_buffer.cursor = new_value.length;

        if mode == CommandMode.List {
            buffer_string, _ := get_buffer_string();
            filter_list(buffer_string);
        }
    }
}

set_buffer_value() {
    switch current_command_mode {
        case CommandMode.Command;
            if command_index >= 0 {
                command := command_strings[command_index];
                memory_copy(command_prompt_buffer.buffer.data, command.data, command.length);
                command_prompt_buffer.length = command.length;
                command_index = -1;
            }
        case CommandMode.Search;
            if search_index >= 0 {
                search := searches[search_index];
                memory_copy(command_prompt_buffer.buffer.data, search.data, search.length);
                command_prompt_buffer.length = search.length;
                search_index = -1;
            }
        case CommandMode.FindAndReplace;
            if replacement_index >= 0 {
                replacement := replacements[replacement_index];
                memory_copy(command_prompt_buffer.buffer.data, replacement.data, replacement.length);
                command_prompt_buffer.length = replacement.length;
                replacement_index = -1;
            }
    }
}

string, bool get_buffer_string() {
    allocated := false;
    buffer_string: string = { length = command_prompt_buffer.length; data = command_prompt_buffer.buffer.data; }
    switch current_command_mode {
        case CommandMode.Command;
            if command_index >= 0 {
                buffer_string = command_strings[command_index];
                allocated = true;
            }
        case CommandMode.Search;
            if search_index >= 0 {
                buffer_string = searches[search_index];
                allocated = true;
            }
        case CommandMode.FindAndReplace;
            if replacement_index >= 0 {
                buffer_string = replacements[replacement_index];
                allocated = true;
            }
    }

    return buffer_string, allocated;
}

string get_command() {
    command: string = { length = command_prompt_buffer.length; data = command_prompt_buffer.buffer.data; }
    if command_index >= 0 {
        command = command_strings[command_index];
    }

    // Remove initial padding
    name_start := 0;
    while name_start < command.length {
        if command[name_start] != ' ' {
            break;
        }
        name_start++;
    }

    // Get the end of the command name
    name_end := name_start;
    while name_end < command.length {
        if command[name_end] == ' ' {
            break;
        }
        name_end++;
    }

    name: string = { length = name_end - name_start; data = command.data + name_start; }
    return name;
}

find_previous_string(string value, bool forward, Array<string> values, int* index) {
    if *index >= 0 {
        if forward {
            each i in *index + 1..values.length - 1 {
                if starts_with(values[i], value) {
                    *index = i;
                    command_prompt_buffer.cursor = values[i].length;
                    return;
                }
            }

            *index = -1;
            command_prompt_buffer.cursor = command_prompt_buffer.length;
        }
        else {
            each i in 0..*index - 1 {
                if starts_with(values[*index - 1 - i], value) {
                    *index = *index - 1 - i;
                    command_prompt_buffer.cursor = values[*index].length;
                    return;
                }
            }
        }
    }
    else if !forward {
        each i in values.length {
            if starts_with(values[values.length - 1 - i], value) {
                *index = values.length - 1 - i;
                command_prompt_buffer.cursor = values[*index].length;
                return;
            }
        }
    }
}

command_strings: Array<string>;
command_index := -1;

searches: Array<string>;
search_index := -1;
current_search_index: u32;

replacements: Array<string>;
replacement_index := -1;

[flags]
enum FindAndReplaceOptions {
    None    = 0x0;
    Confirm = 0x1;
}
