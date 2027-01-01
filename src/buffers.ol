// Buffer rendering
draw_buffers() {
    if !is_font_ready(settings.font_size) return;

    workspace := get_workspace();

    bottom_window, bottom_focused, bottom_selected, bottom_full_width := get_bottom_window(workspace);

    if workspace.left_window.displayed && workspace.right_window.displayed {
        draw_divider(bottom_window == null);
    }

    if workspace.left_window.displayed {
        draw_buffer_window(workspace, workspace.left_window.buffer_window, -1.0, workspace.current_window == SelectedWindow.Left && !bottom_focused, !workspace.right_window.displayed, false);
    }

    if workspace.right_window.displayed {
        x := 0.0;
        if !workspace.left_window.displayed {
            x = -1.0;
        }
        draw_buffer_window(workspace, workspace.right_window.buffer_window, x, workspace.current_window == SelectedWindow.Right && !bottom_focused, !workspace.left_window.displayed, false);
    }

    if bottom_window {
        draw_buffer_window(workspace, bottom_window, -1.0, bottom_focused && bottom_selected, bottom_full_width, true);
    }

    draw_debugger_views(workspace);

    draw_command();
}

draw_divider(bool full_height) {
    divider_quad: QuadInstanceData = {
        color = appearance.font_color;
        flags = QuadFlags.Solid;
        width = 2.0 / settings.window_width;
    }

    if full_height {
        divider_quad = {
            position = { y = global_font_config.divider_y; }
            height = global_font_config.divider_height;
        }
    }
    else {
        divider_quad = {
            position = { y = global_font_config.divider_y_with_bottom_window; }
            height = global_font_config.divider_height_with_bottom_window;
        }
    }

    draw_quad(&divider_quad, 1);
}

draw_buffer_window(Workspace* workspace, BufferWindow* window, float x, bool selected, bool full_width, bool is_run_window) {
    if window == null {
        window = &scratch_window;
    }

    line_max_x := x + 1.0;
    if full_width line_max_x += 1.0;

    initial_y := 1.0 - global_font_config.first_line_offset;

    max_lines, _ := determine_max_lines_and_scroll_offset(window);
    if is_run_window {
        initial_y -= global_font_config.line_height * (global_font_config.max_lines_with_bottom_window + 1);
    }

    info_quad: QuadInstanceData = {
        color = appearance.current_line_color;
        position = {
            x = (x + line_max_x) / 2;
            y = initial_y - max_lines * global_font_config.line_height + global_font_config.block_y_offset;
            z = 0.2;
        }
        flags = QuadFlags.Solid;
        width = line_max_x - x;
        height = global_font_config.line_height;
    }

    draw_quad(&info_quad, 1);

    buffer := window.buffer;
    if buffer == null {
        return;
    }

    lock_buffer_read(buffer);
    defer unlock_buffer_read(buffer);
    if buffer.closed return;

    current_debugger_line := -1;
    if workspace.debugger_data.running && !workspace.debugger_data.command_executing && workspace.debugger_data.paused_buffer == buffer {
        current_debugger_line = workspace.debugger_data.paused_line;
    }

    if appearance.background_color.w != 1.0 {
        line_background_quad: QuadInstanceData = {
            color = {
                x = appearance.background_color.x;
                y = appearance.background_color.y;
                z = appearance.background_color.z;
                w = 1.0;
            }
            position = {
                x = x + global_font_config.quad_advance * buffer.line_count_digits / 2.0;
                y = initial_y + global_font_config.first_line_offset - global_font_config.line_height * max_lines / 2.0 - global_font_config.line_height;
                z = 0.4;
            }
            flags = QuadFlags.Solid;
            width = global_font_config.quad_advance * buffer.line_count_digits;
            height = global_font_config.line_height * max_lines;
        }

        draw_quad(&line_background_quad, 1);
    }

    line := buffer.lines;
    line_number: u32 = 1;
    line_cursor: u32;
    cursor_line: u32 = clamp(window.line, 0, buffer.line_count - 1) + 1;
    available_lines_to_render := max_lines;
    y := initial_y;

    if buffer.hex_view {
        byte_line: Array<u8>[bytes_per_line];

        bytes := 0;
        byte_column := 0;
        cursor_column := -1;
        while line != null && available_lines_to_render > 0 {
            line_has_cursor := false;
            if line_number == cursor_line {
                line_has_cursor = true;
                line_cursor = clamp(window.cursor, 0, line.length);
            }

            if line.length {
                each i in clamp(line.length, 0, line_buffer_length) {
                    if !add_byte_to_line(line.data.data[i], &bytes, byte_line, &byte_column, x, &y, &available_lines_to_render, window.start_byte, line_has_cursor && i == line_cursor, &cursor_column)
                        break;
                }

                child := line.child;
                start := line_buffer_length;
                while child != null && available_lines_to_render > 0 {
                    each i in child.length {
                        if !add_byte_to_line(child.data.data[i], &bytes, byte_line, &byte_column, x, &y, &available_lines_to_render, window.start_byte, line_has_cursor && i + start == line_cursor, &cursor_column)
                            break;
                    }

                    child = child.next;
                    start += line_buffer_length;
                }
            }

            if line.next {
                add_byte_to_line('\n', &bytes, byte_line, &byte_column, x, &y, &available_lines_to_render, window.start_byte, line_has_cursor && line_cursor == line.length, &cursor_column);
            }

            line = line.next;
            line_number++;
        }

        if available_lines_to_render > 0 && byte_column > 0 {
            draw_byte_line(bytes, byte_line, byte_column, cursor_column, x, y);
        }
    }
    else {
        start_line := clamp(window.start_line, 0, buffer.line_count - 1);
        digits := buffer.line_count_digits;
        max_chars := calculate_max_chars_per_line(window, digits);
        breakpoint := buffer.breakpoints;

        visual_start_line, visual_end_line := -1;
        if selected {
            switch edit_mode {
                case EditMode.Visual;
                case EditMode.VisualLine;
                case EditMode.VisualBlock; {
                    visual_start_line = visual_mode_data.line + 1;
                    visual_end_line = cursor_line;
                    if cursor_line <= visual_mode_data.line {
                        visual_start_line = cursor_line;
                        visual_end_line = visual_mode_data.line + 1;
                    }
                }
            }
        }

        // Render the file text
        render_line_state := init_render_line_state(buffer);
        line = get_window_start_line(window, buffer, start_line);
        line_number = start_line + 1;

        if start_line > 0 {
            prepare_render_at_line(buffer, &render_line_state, start_line, line);
            while breakpoint != null && breakpoint.line <= start_line {
                breakpoint = breakpoint.next;
            }
        }

        thinking_count := 0;
        if !workspace.agent_data.display_thinking && line != null {
            prev := line.previous;
            while prev != null && (prev.flags & BufferLineFlags.Thinking) == BufferLineFlags.Thinking {
                thinking_count++;
                prev = prev.previous;
            }
        }

        while line != null && available_lines_to_render > 0 {
            if (line.flags & BufferLineFlags.Thinking) == BufferLineFlags.Thinking && !workspace.agent_data.display_thinking {
                // Don't render thinking when disabled
                thinking_count++;
            }
            else {
                if thinking_count {
                    thinking_count_x := x + (buffer.line_count_digits  + 1) * global_font_config.quad_advance;
                    render_text(settings.font_size, thinking_count_x, y, appearance.syntax_colors[cast(u8, SyntaxColor.Purple)], vec4(), "% lines of thinking", thinking_count);
                    y -= global_font_config.line_height;
                    available_lines_to_render--;
                    thinking_count = 0;
                    if available_lines_to_render == 0 break;
                }

                cursor, visual_start, visual_end := -1;

                if window == get_terminal_window(workspace) &&
                    !workspace.terminal_data.running &&
                    workspace.terminal_data.writing &&
                    line_number == workspace.terminal_data.command_line_index + 1 {
                    cursor = workspace.terminal_data.command_write_cursor;
                }
                else if line_number == cursor_line ||
                    (edit_mode == EditMode.BlockInsert && selected &&
                    line_number >= (block_insert_data.start_line + 1) &&
                    line_number <= (block_insert_data.end_line + 1)) {
                    if edit_mode == EditMode.BlockInsert {
                        block_line := get_buffer_line(buffer, block_insert_data.start_line);
                        target_column := utf8_column_at_byte(block_line, window.cursor);
                        if utf8_char_count(line) < target_column {
                            cursor = -1;
                        }
                        else {
                            cursor = cast(int, utf8_byte_at_column(line, target_column));
                        }
                    }
                    else {
                        cursor = window.cursor;

                        if line.length == 0 {
                            cursor = 0;
                        }
                        else if cursor >= line.length {
                            if edit_mode != EditMode.Normal {
                                cursor = line.length;
                            }
                            else {
                                cursor = utf8_prev_char(line, cast(u32, line.length));
                            }
                        }
                        else {
                            cursor = utf8_align_cursor(line, cast(u32, cursor));
                        }
                    }

                    if cursor >= 0 {
                        line_cursor = utf8_column_at_byte(line, cast(u32, cursor));
                    }
                    else {
                        line_cursor = 0;
                    }
                }

                if line_number >= visual_start_line && line_number <= visual_end_line {
                    visual_start = 0;
                    visual_end = line.length - 1;
                    switch edit_mode {
                        case EditMode.Visual; {
                            if visual_start_line == visual_end_line {
                                if cursor > visual_mode_data.cursor {
                                    visual_start = visual_mode_data.cursor;
                                    visual_end = cursor;
                                }
                                else {
                                    visual_start = cursor;
                                    visual_end = visual_mode_data.cursor;
                                }
                            }
                            else if line_number == visual_start_line {
                                if cursor == -1 {
                                    visual_start = visual_mode_data.cursor;
                                }
                                else {
                                    visual_start = cursor;
                                }
                            }
                            else if line_number == visual_end_line {
                                if cursor == -1 {
                                    visual_end = visual_mode_data.cursor;
                                }
                                else {
                                    visual_end = cursor;
                                }
                            }
                        }
                        case EditMode.VisualBlock; {
                            start_column, end_column := get_visual_block_columns(buffer, window);
                            if utf8_char_count(line) <= start_column {
                                visual_start = -1;
                                visual_end = -1;
                            }
                            else {
                                visual_start = cast(int, utf8_byte_at_column(line, start_column));
                                visual_end = cast(int, utf8_byte_at_column(line, end_column));
                            }
                        }
                    }
                }

                has_breakpoint := false;
                if breakpoint != null && breakpoint.line == line_number {
                    has_breakpoint = true;
                    breakpoint = breakpoint.next;
                }

                debug_line := line_number == current_debugger_line;

                lines := render_line(&render_line_state, line, x, y, line_number, digits, max_chars, cursor, selected, line_max_x, available_lines_to_render, visual_start, visual_end, has_breakpoint, debug_line);
                y -= global_font_config.line_height * lines;
                available_lines_to_render -= lines;
            }

            line = line.next;
            line_number++;
        }

        if thinking_count > 0 && available_lines_to_render > 0 {
            thinking_count_x := x + (buffer.line_count_digits  + 1) * global_font_config.quad_advance;
            render_text(settings.font_size, thinking_count_x, y, appearance.syntax_colors[cast(u8, SyntaxColor.Purple)], vec4(), "% lines of thinking", thinking_count);
            thinking_count = 0;
        }
    }

    // Render the file information
    y = initial_y - global_font_config.line_height * max_lines;
    highlight_color: Vector4;
    if selected {
        mode_string := empty_string;
        switch edit_mode {
            case EditMode.Normal; {
                highlight_color = appearance.normal_mode_color;
                mode_string = " NORMAL ";
            }
            case EditMode.Insert;
            case EditMode.BlockInsert; {
                highlight_color = appearance.insert_mode_color;
                mode_string = " INSERT ";
            }
            case EditMode.Visual; {
                highlight_color = appearance.visual_mode_color;
                mode_string = " VISUAL ";
            }
            case EditMode.VisualLine; {
                highlight_color = appearance.visual_mode_color;
                mode_string = " V-LINE ";
            }
            case EditMode.VisualBlock; {
                highlight_color = appearance.visual_mode_color;
                mode_string = " V-BLOCK ";
            }
        }

        if current_command_mode == CommandMode.Command {
            mode_string = " COMMAND ";
        }

        if workspace.terminal_data.writing {
            highlight_color = appearance.insert_mode_color;
            mode_string = " TERMINAL ";
        }

        if buffer.hex_view {
            highlight_color = appearance.normal_mode_color;
            mode_string = " HEX ";
        }

        render_text(mode_string, settings.font_size, x, y, appearance.font_color, highlight_color);
        x += mode_string.length * global_font_config.quad_advance;
    }

    title := buffer.relative_path;
    if buffer.title != null {
        title = buffer.title();
    }

    render_text(title, settings.font_size, x + global_font_config.quad_advance, y, appearance.font_color, vec4());

    render_text(settings.font_size, line_max_x, y, appearance.font_color, highlight_color, " %/% % ", TextAlignment.Right, cursor_line, buffer.line_count, line_cursor + 1);
}

// Opening buffers with files
BufferWindow* open_file_buffer(string path, bool allocate_path, bool reload = false) {
    workspace := get_workspace();
    close_diff_view(workspace);
    buffer := get_or_open_file_buffer(workspace, path, path, allocate_path, reload);
    if buffer == null return null;

    return open_buffer_window(workspace, buffer);
}

Buffer* open_workspace_file_buffer(Workspace* workspace, string path, string relative_path) {
    return get_or_open_file_buffer(workspace, path, relative_path, true, false, true);
}

Buffer* find_workspace_buffer(Workspace* workspace, string relative_path) {
    path_hash := hash_buffer_path(relative_path);
    return find_buffer_in_range(workspace.scratch_buffer.next, null, path_hash, relative_path);
}

u64 hash_buffer_path(string path) {
    hash: u64 = 14695981039346656037;
    each i in path.length {
        hash = (hash ^ cast(u64, path[i])) * 1099511628211;
    }
    return hash;
}

Buffer* get_or_open_file_buffer(Workspace* workspace, string path, string relative_path, bool allocate_path, bool reload = false, bool force_allocation = false) {
    path_hash := hash_buffer_path(relative_path);
    head_before_load := workspace.scratch_buffer.next;
    existing := find_buffer_in_range(head_before_load, null, path_hash, relative_path);

    if existing != null && !reload {
        return existing;
    }

    if existing == null {
        existing = find_buffer_in_range(head_before_load, null, path_hash, relative_path, true);
    }

    if is_directory(path) {
        return null;
    }

    reloading_existing := existing != null;

    line := allocate_line();
    loaded_buffer: Buffer = {
        syntax = get_syntax_for_file(path);
        line_count = 1;
        line_count_digits = 1;
        lines = line;
        last_line = line;
    }

    size := file_size(path);

    free_file: bool;
    allocator: Allocate;
    if can_temp_allocate(size) && !force_allocation {
        allocator = temp_allocate;
    }
    else {
        allocator = allocate;
        free_file = true;
    }

    found, file := read_file(path, allocator);
    if found {
        if is_file_binary(file) {
            loaded_buffer = {
                hex_view = true;
                is_binary = true;
            }
            add_text_to_line(null, line, file);
        }
        else {
            add_text_to_end_of_buffer(&loaded_buffer, file, false);
        }

        if free_file {
            free_allocation(file.data);
        }
    }

    if reloading_existing {
        lock_buffer_write(existing);
        if !reload && !existing.closed {
            unlock_buffer_write(existing);
            free_lines(loaded_buffer.lines);
            return existing;
        }

        was_closed := existing.closed;
        old_lines := existing.lines;
        existing.lines = loaded_buffer.lines;
        existing.last_line = loaded_buffer.last_line;
        existing.line_count = loaded_buffer.line_count;
        existing.line_count_digits = loaded_buffer.line_count_digits;
        existing.hex_view = loaded_buffer.hex_view;
        existing.is_binary = loaded_buffer.is_binary;
        existing.syntax = loaded_buffer.syntax;
        existing.has_changes = false;
        existing.closed = false;
        mark_buffer_changed(existing, 0);
        unlock_buffer_write(existing);

        if was_closed {
            atomic_increment(&workspace.buffers_count);
        }

        free_lines(old_lines);
        return existing;
    }

    if allocate_path {
        allocate_strings(&relative_path);
    }

    new_buffer := new<Buffer>();
    *new_buffer = loaded_buffer;
    new_buffer.path_allocated = allocate_path;
    new_buffer.relative_path = relative_path;
    new_buffer.path_hash = path_hash;

    checked_up_to := head_before_load;
    while true {
        head := workspace.scratch_buffer.next;
        duplicate := find_buffer_in_range(head, checked_up_to, path_hash, relative_path);
        if duplicate != null {
            free_buffer(new_buffer, true, true);
            return duplicate;
        }

        new_buffer.next = head;
        if compare_exchange(&workspace.scratch_buffer.next, new_buffer, head) == head {
            atomic_increment(&workspace.buffers_count);
            return new_buffer;
        }

        checked_up_to = head;
    }

    return new_buffer;
}

bool is_file_binary(string file) {
    return simd_contains_zero_byte(file.data, cast(u64, clamp(file.length, 0, 500)));
}

BufferWindow* open_buffer_window(Workspace* workspace, Buffer* buffer) {
    if buffer == null return null;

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
    else {
        record_jump(editor_window.buffer_window);
    }
    editor_window.buffer_window = open_or_create_buffer_window(buffer, editor_window.buffer_window);
    workspace.bottom_window_selected = false;

    return editor_window.buffer_window;
}

switch_or_focus_buffer(SelectedWindow window) {
    workspace := get_workspace();
    if workspace.diff_data.displayed {
        switch_diff_window(window);
        return;
    }

    if window != workspace.current_window {
        switch_to_buffer(window);
        return;
    }

    switch window {
        case SelectedWindow.Left; {
            workspace.right_window.displayed = false;
        }
        case SelectedWindow.Right; {
            workspace.left_window.displayed = false;
        }
    }
}

switch_to_buffer(SelectedWindow window) {
    workspace := get_workspace();
    if workspace.diff_data.displayed {
        switch_diff_window(window);
        return;
    }

    defer {
        reset_key_command();
        reset_post_movement_command();
        edit_mode = EditMode.Normal;
    }

    debugger_window := get_debugger_window(workspace);
    if workspace.bottom_window_selected && debugger_window != null {
        workspace.debugger_data.views_focused = window == SelectedWindow.Right;
        return;
    }
    else if window != workspace.current_window {
        original_window, new_window: EditorWindow*;
        switch window {
            case SelectedWindow.Left; {
                original_window = &workspace.right_window;
                new_window = &workspace.left_window;
            }
            case SelectedWindow.Right; {
                original_window = &workspace.left_window;
                new_window = &workspace.right_window;
            }
        }

        assert(original_window != null && new_window != null);

        if !new_window.displayed {
            if original_window.buffer_window != null && original_window.buffer_window.is_static_window {
                return;
            }
            if new_window.buffer_window == null
                new_window.buffer_window = copy_buffer_window_stack(original_window.buffer_window);
            new_window.displayed = true;
        }
    }

    workspace.bottom_window_selected = false;
    workspace.current_window = window;
}

toggle_bottom_buffer_selection(bool selected) {
    workspace := get_workspace();
    if get_debugger_window(workspace) != null {
        workspace.bottom_window_selected = selected;
        if selected {
            workspace.debugger_data.views_focused = workspace.current_window == SelectedWindow.Right;
        }
        else {
            workspace.debugger_data.views_focused = false;
        }
    }
    else if get_run_window(workspace) != null || get_terminal_window(workspace) != null {
        workspace.bottom_window_selected = selected;
    }
}

swap_top_buffer() {
    workspace := get_workspace();
    editor_window: EditorWindow*;
    switch workspace.current_window {
        case SelectedWindow.Left;
            editor_window = &workspace.left_window;
        case SelectedWindow.Right;
            editor_window = &workspace.right_window;
    }

    if editor_window.buffer_window != null && editor_window.buffer_window.is_static_window {
        editor_window.buffer_window = editor_window.buffer_window.next;
        return;
    }

    record_jump(editor_window.buffer_window);

    if editor_window.buffer_window != null && editor_window.buffer_window.next != null {
        swap_from := editor_window.buffer_window;
        swap_to := editor_window.buffer_window.next;

        if swap_to.next {
            swap_to.next.previous = swap_from;
        }

        swap_from.next = swap_to.next;
        swap_from.previous = swap_to;
        swap_to.next = swap_from;
        swap_to.previous = null;

        editor_window.buffer_window = swap_to;
    }
}

set_current_location(Buffer* buffer, u32 line, u32 cursor) {
    if buffer == null return;

    workspace := get_workspace();

    buffer_window: BufferWindow*;
    switch workspace.current_window {
        case SelectedWindow.Left; {
            workspace.left_window.buffer_window = open_or_create_buffer_window(buffer, workspace.left_window.buffer_window);
            buffer_window = workspace.left_window.buffer_window;
        }
        case SelectedWindow.Right; {
            workspace.right_window.buffer_window = open_or_create_buffer_window(buffer, workspace.right_window.buffer_window);
            buffer_window = workspace.right_window.buffer_window;
        }
    }

    buffer_window.line = line;
    buffer_window.cursor = cursor;
    adjust_start_line(buffer_window);
}

close_window(bool save) {
    workspace := get_workspace();
    if workspace.diff_data.displayed {
        close_diff_view(workspace);
        return;
    }

    editor_window, other_window: EditorWindow*;
    switch workspace.current_window {
        case SelectedWindow.Left; {
            editor_window = &workspace.left_window;
            other_window = &workspace.right_window;
            workspace.current_window = SelectedWindow.Right;
        }
        case SelectedWindow.Right; {
            editor_window = &workspace.right_window;
            other_window = &workspace.left_window;
            workspace.current_window = SelectedWindow.Left;
        }
    }

    clear_jumps(&editor_window.current_jump);

    buffer_window := editor_window.buffer_window;
    while buffer_window {
        if !buffer_window.is_static_window && save {
            save_buffer(buffer_window.buffer);
        }

        next := buffer_window.next;
        if !buffer_window.is_static_window {
            free_allocation(buffer_window);
        }
        else {
            buffer_window.previous = null;
            buffer_window.next = null;
        }
        buffer_window = next;
    }

    editor_window.buffer_window = null;
    editor_window.displayed = false;

    if !other_window.displayed {
        result := close_current_workspace(true, true);
        if result == CloseWorkspaceResult.NoWorkspacesActive {
            signal_shutdown();
        }
    }
}

close_current_buffer() {
    workspace := get_workspace();
    if workspace.bottom_window_selected {
        return;
    }

    editor_window: EditorWindow*;
    switch workspace.current_window {
        case SelectedWindow.Left;
            editor_window = &workspace.left_window;
        case SelectedWindow.Right;
            editor_window = &workspace.right_window;
    }

    buffer_window := editor_window.buffer_window;
    if buffer_window == null || buffer_window.buffer == null {
        return;
    }

    if buffer_window.is_static_window {
        editor_window.buffer_window = buffer_window.next;
        if editor_window.buffer_window {
            editor_window.buffer_window.previous = null;
        }
        else if editor_window.displayed {
            editor_window.buffer_window = allocate_buffer_window(&workspace.scratch_buffer, null);
        }
        buffer_window.previous = null;
        buffer_window.next = null;
        return;
    }

    if buffer_window.buffer.is_scratch {
        if buffer_window.next != null {
            remove_buffer_from_editor_window(workspace, editor_window, buffer_window.buffer);
        }
        return;
    }

    close_buffer(workspace, buffer_window.buffer);
}

close_buffer(Workspace* workspace, Buffer* buffer) {
    if workspace == null || buffer == null || buffer.is_scratch {
        return;
    }

    lock_buffer_write(buffer);
    if buffer.closed {
        unlock_buffer_write(buffer);
        return;
    }

    buffer.closed = true;

    old_lines := buffer.lines;
    buffer.lines = null;
    buffer.last_line = null;
    buffer.line_count = 0;
    buffer.line_count_digits = 0;
    buffer.syntax_valid_line = null;
    buffer.syntax_valid_line_count = 0;
    buffer.structure_generation++;

    clear_buffer_changes(buffer);

    old_escape_codes := buffer.escape_codes;
    buffer.escape_codes = null;
    buffer.last_escape_code = null;

    old_breakpoints := buffer.breakpoints;
    buffer.breakpoints = null;
    unlock_buffer_write(buffer);

    free_lines(old_lines);
    free_escape_codes(old_escape_codes);
    clear_and_free_buffer_breakpoints(workspace, buffer, old_breakpoints);

    atomic_decrement(&workspace.buffers_count);

    remove_buffer_from_editor_window(workspace, &workspace.left_window, buffer);
    remove_buffer_from_editor_window(workspace, &workspace.right_window, buffer);

    remove_buffer_jumps(&workspace.left_window.current_jump, buffer);
    remove_buffer_jumps(&workspace.right_window.current_jump, buffer);

    if workspace.debugger_data.paused_buffer == buffer {
        workspace.debugger_data.paused_buffer = null;
    }

    if find_and_replace_data.buffer == buffer {
        find_and_replace_data.buffer = null;
        find_and_replace_data.buffer_window = null;
    }

    edit_mode = EditMode.Normal;
    reset_key_command();
    reset_post_movement_command();
}

// Saving buffers to a file
bool, u32, u32, string save_buffer(Buffer* buffer) {
    workspace := get_workspace();
    return save_buffer(workspace, buffer);
}

bool, u32, u32, string save_buffer(Workspace* workspace, Buffer* buffer) {
    if buffer == null || buffer.is_scratch {
        return true, 0, 0, empty_string;
    }

    lock_buffer_write(buffer);
    success, lines_written, bytes_written, path := save_buffer_unlocked(workspace, buffer);
    unlock_buffer_write(buffer);

    if success && buffer.on_save != null {
        buffer.on_save();
    }

    return success, lines_written, bytes_written, path;
}

bool, u32, u32, string save_buffer_unlocked(Workspace* workspace, Buffer* buffer) {
    if buffer == null || buffer.is_scratch {
        return true, 0, 0, empty_string;
    }

    lines_written, bytes_written: u32;
    buffer.has_changes = false;

    path := temp_string(workspace.directory, "/", buffer.relative_path);
    create_directories_recursively(path);
    opened, file := open_file(path, FileFlags.Create | FileFlags.Truncate);
    if !opened return false, 0, 0, buffer.relative_path;

    defer close_file(file);

    text_buffer_max: u32 = 16384; #const
    text_buffer: CArray<u8>[text_buffer_max];
    text_buffer_length: u32 = 0;

    line := buffer.lines;
    while line {
        // Trim the whitespace from the current line
        if trim_line(line) {
            // If the line is now empty, find the next line that is not empty
            //   If there is not a next line, free the remaining lines and break
            //   If there is a next line, go to that line and zero out the lines on the way
            next_line_with_text := get_next_line_with_text(line);
            if next_line_with_text {
                while line != next_line_with_text {
                    if text_buffer_length >= text_buffer_max {
                        write_buffer_to_file(file, &text_buffer, text_buffer_length);
                        text_buffer_length = 0;
                    }
                    text_buffer[text_buffer_length++] = '\n';
                    lines_written++;
                    bytes_written++;
                    line = line.next;
                }
            }
            else {
                next_line := line.next;
                line.next = null;

                if line.previous != null {
                    line.previous.next = null;
                    buffer.last_line = line.previous;
                    free_line(line);
                    buffer.line_count--;
                }
                else {
                    buffer.last_line = line;
                }

                while next_line {
                    next_next_line := next_line.next;
                    free_line(next_line);
                    next_line = next_next_line;
                    buffer.line_count--;
                }

                mark_buffer_changed(buffer);
                calculate_line_digits(buffer);
                break;
            }
        }
        // Write the line to the file, and go to the next
        else {
            head_length: u32 = clamp(line.length, 0, line_buffer_length);
            if text_buffer_length + head_length > text_buffer_max {
                write_buffer_to_file(file, &text_buffer, text_buffer_length);
                text_buffer_length = 0;
            }
            memory_copy(&text_buffer[text_buffer_length], line.data.data, head_length);
            text_buffer_length += head_length;

            if line.child {
                child := line.child;
                while child {
                    child_length: u32 = cast(u32, child.length);
                    if text_buffer_length + child_length > text_buffer_max {
                        write_buffer_to_file(file, &text_buffer, text_buffer_length);
                        text_buffer_length = 0;
                    }
                    memory_copy(&text_buffer[text_buffer_length], child.data.data, child_length);
                    text_buffer_length += child_length;
                    child = child.next;
                }
            }

            if text_buffer_length >= text_buffer_max {
                write_buffer_to_file(file, &text_buffer, text_buffer_length);
                text_buffer_length = 0;
            }
            text_buffer[text_buffer_length++] = '\n';
            lines_written++;
            bytes_written += line.length + 1;
            line = line.next;
        }
    }

    if text_buffer_length > 0 {
        write_buffer_to_file(file, &text_buffer, text_buffer_length);
    }

    return true, lines_written, bytes_written, buffer.relative_path;
}

// Visual mode helpers
u32, u32 get_visual_start_and_end_lines(BufferWindow* buffer_window) {
    start_line, end_line: u32;
    if visual_mode_data.line > buffer_window.line {
        start_line = buffer_window.line;
        end_line = visual_mode_data.line;
    }
    else {
        start_line = visual_mode_data.line;
        end_line = buffer_window.line;
    }

    return start_line, end_line;
}

u32, u32 get_visual_start_and_end_cursors(BufferWindow* buffer_window) {
    start_cursor, end_cursor: u32;
    if visual_mode_data.cursor > buffer_window.cursor {
        start_cursor = buffer_window.cursor;
        end_cursor = visual_mode_data.cursor;
    }
    else {
        start_cursor = visual_mode_data.cursor;
        end_cursor = buffer_window.cursor;
    }

    return start_cursor, end_cursor;
}

u32, u32 get_visual_block_columns(Buffer* buffer, BufferWindow* buffer_window) {
    anchor_line := get_buffer_line(buffer, visual_mode_data.line);
    cursor_line := get_buffer_line(buffer, buffer_window.line);
    anchor_column := utf8_column_at_byte(anchor_line, visual_mode_data.cursor);
    cursor_column := utf8_column_at_byte(cursor_line, buffer_window.cursor);

    if anchor_column > cursor_column {
        return cursor_column, anchor_column;
    }
    return anchor_column, cursor_column;
}

move_to_visual_mode_boundary(bool end) {
    buffer_window, buffer := get_current_window_and_buffer();
    if buffer_window == null || buffer == null {
        return;
    }

    _: u32;
    switch edit_mode {
        case EditMode.Visual; {
            if buffer_window.line == visual_mode_data.line {
                if end {
                    if buffer_window.cursor < visual_mode_data.cursor {
                        buffer_window.cursor = visual_mode_data.cursor;
                    }
                }
                else {
                    if visual_mode_data.cursor < buffer_window.cursor {
                        buffer_window.cursor = visual_mode_data.cursor;
                    }
                }
            }
            else if end {
                if buffer_window.line < visual_mode_data.line {
                    buffer_window.line = visual_mode_data.line;
                    buffer_window.cursor = visual_mode_data.cursor;
                }
            }
            else if visual_mode_data.line < buffer_window.line {
                buffer_window.line = visual_mode_data.line;
                buffer_window.cursor = visual_mode_data.cursor;
            }
        }
        case EditMode.VisualLine; {
            if end {
                _, buffer_window.line = get_visual_start_and_end_lines(buffer_window);
                line := get_buffer_line(buffer, buffer_window.line);
                buffer_window.cursor = line.length;
            }
            else {
                buffer_window.line, _ = get_visual_start_and_end_lines(buffer_window);
                buffer_window.cursor = 0;
            }
        }
        case EditMode.VisualBlock; {
            start_line, end_line := get_visual_start_and_end_lines(buffer_window);
            start_column, end_column := get_visual_block_columns(buffer, buffer_window);
            if end {
                buffer_window.line = end_line;
                line := get_buffer_line(buffer, start_line);
                buffer_window.cursor = utf8_byte_at_column(line, end_column + 1);
            }
            else {
                buffer_window.line = start_line;
                line := get_buffer_line(buffer, start_line);
                buffer_window.cursor = utf8_byte_at_column(line, start_column);
            }
        }
    }

    adjust_start_line(buffer_window);
}

string get_selected_text() {
    buffer_window, buffer := get_current_window_and_buffer();
    if buffer_window == null || buffer == null {
        return empty_string;
    }

    start_line, end_line := get_visual_start_and_end_lines(buffer_window);
    result: string;

    if start_line == end_line {
        line := get_buffer_line(buffer, start_line);
        if edit_mode == EditMode.VisualLine {
            result = { length = clamp(line.length, 0, line_buffer_length); data = line.data.data; }
        }
        else {
            start_cursor, end_cursor := get_visual_start_and_end_cursors(buffer_window);
            max_length := clamp(line.length, 0, line_buffer_length);
            if start_cursor < max_length {
                start_cursor = utf8_align_cursor(line, start_cursor);
                end_exclusive := utf8_next_char(line, clamp(end_cursor, start_cursor, max_length - 1));
                if end_exclusive > max_length end_exclusive = max_length;
                result = {
                    length = end_exclusive - start_cursor;
                    data = line.data.data + start_cursor;
                }
            }
        }
    }

    return result;
}

copy_selected_lines() {
    buffer_window, buffer := get_current_window_and_buffer();
    if buffer_window == null || buffer == null {
        return;
    }

    start_line, end_line := get_visual_start_and_end_lines(buffer_window);
    copy_lines(buffer_window, buffer, start_line, end_line);
}

copy_lines(u32 start_line, u32 end_line) {
    buffer_window, buffer := get_current_window_and_buffer();
    if buffer_window == null || buffer == null {
        return;
    }

    copy_lines(buffer_window, buffer, start_line, end_line);
}

copy_lines(BufferWindow* buffer_window, Buffer* buffer, u32 start_line, u32 end_line) {
    line := get_buffer_line(buffer, start_line);
    copy_string: string;

    current_line := line;
    line_number := start_line;
    while line_number <= end_line {
        copy_string.length += current_line.length;

        if line_number != end_line {
            copy_string.length++;
        }

        current_line = current_line.next;
        line_number++;
    }

    copy_string.data = allocate(copy_string.length);

    current_line = line;
    line_number = start_line;
    i := 0;
    while line_number <= end_line {
        i = copy_line_into_buffer(copy_string.data, current_line, i);

        if line_number != end_line {
            copy_string[i] = '\n';
            i++;
        }

        current_line = current_line.next;
        line_number++;
    }

    save_string_to_clipboard(copy_string, ClipboardMode.Lines);
}

copy_selected() {
    buffer_window, buffer := get_current_window_and_buffer();
    if buffer_window == null || buffer == null {
        return;
    }

    buffer_window.line = clamp(buffer_window.line, 0, buffer.line_count - 1);

    switch edit_mode {
        case EditMode.Visual; {
            copy_selected(buffer_window, buffer, buffer_window.line, buffer_window.cursor, visual_mode_data.line, visual_mode_data.cursor);
        }
        case EditMode.VisualBlock; {
            start_line, end_line := get_visual_start_and_end_lines(buffer_window);
            start_column, end_column := get_visual_block_columns(buffer, buffer_window);
            copy_block(buffer, start_line, start_column, end_line, end_column);
        }
    }
}

copy_block(Buffer* buffer, u32 start_line, u32 start_column, u32 end_line, u32 end_column) {
    copy_string: string;
    block_columns := end_column - start_column + 1;

    line := get_buffer_line(buffer, start_line);
    current_line := line;
    line_number := start_line;
    while line_number <= end_line {
        char_count := utf8_char_count(current_line);
        if start_column >= char_count {
            copy_string.length += block_columns;
        }
        else {
            line_start_byte := utf8_byte_at_column(current_line, start_column);
            if end_column < char_count {
                line_end_exclusive := utf8_byte_at_column(current_line, end_column + 1);
                copy_string.length += line_end_exclusive - line_start_byte;
            }
            else {
                copy_string.length += (current_line.length - line_start_byte) + (end_column + 1 - char_count);
            }
        }

        if line_number != end_line {
            copy_string.length++;
        }

        current_line = current_line.next;
        line_number++;
    }

    copy_string.data = allocate(copy_string.length);

    current_line = line;
    line_number = start_line;
    i: u32;
    while line_number <= end_line {
        char_count := utf8_char_count(current_line);
        if start_column >= char_count {
            each j in block_columns {
                copy_string[i++] = ' ';
            }
        }
        else {
            line_start_byte := utf8_byte_at_column(current_line, start_column);
            if end_column < char_count {
                line_end_exclusive := utf8_byte_at_column(current_line, end_column + 1);
                if line_end_exclusive > line_start_byte {
                    i = copy_line_into_buffer(copy_string.data, current_line, i, line_start_byte, cast(s32, line_end_exclusive - 1));
                }
            }
            else {
                i = copy_line_into_buffer(copy_string.data, current_line, i, line_start_byte, cast(s32, current_line.length - 1));
                each j in end_column + 1 - char_count {
                    copy_string[i++] = ' ';
                }
            }
        }

        if line_number != end_line {
            copy_string.data[i++] = '\n';
        }

        current_line = current_line.next;
        line_number++;
    }

    save_string_to_clipboard(copy_string, ClipboardMode.Block);
}

copy_remaining_line() {
    buffer_window, buffer := get_current_window_and_buffer();
    if buffer_window == null || buffer == null {
        return;
    }

    buffer_window.line = clamp(buffer_window.line, 0, buffer.line_count - 1);
    copy_selected(buffer_window, buffer, buffer_window.line, buffer_window.cursor, buffer_window.line, 0xFFFFFFF);
}

copy_selected(u32 line_1, u32 cursor_1, u32 line_2, u32 cursor_2) {
    buffer_window, buffer := get_current_window_and_buffer();
    if buffer_window == null || buffer == null {
        return;
    }

    copy_selected(buffer_window, buffer, line_1, cursor_1, line_2, cursor_2);
}

copy_selected(BufferWindow* buffer_window, Buffer* buffer, u32 line_1, u32 cursor_1, u32 line_2, u32 cursor_2, bool include_end = true) {
    copy_string: string;

    if line_1 == line_2 {
        line := get_buffer_line(buffer, line_1);

        if line.length {
            start_cursor, end_cursor: u32;
            if cursor_1 < cursor_2 {
                start_cursor = clamp_normal_cursor(line, cursor_1);
                end_cursor = clamp_normal_cursor(line, cursor_2);
            }
            else {
                start_cursor = clamp_normal_cursor(line, cursor_2);
                end_cursor = clamp_normal_cursor(line, cursor_1);
            }

            if include_end end_cursor = utf8_next_char(line, end_cursor);

            copy_length := end_cursor - start_cursor;
            if copy_length {
                copy_string = { length = copy_length; data = allocate(copy_length); }
                copy_line_into_buffer(copy_string.data, line, 0, start_cursor, end_cursor - 1);
            }
        }
    }
    else {
        start_line_number, start_cursor, end_line_number, end_cursor: u32;
        if line_1 < line_2 {
            start_line_number = line_1;
            end_line_number = line_2;
        }
        else {
            start_line_number = line_2;
            end_line_number = line_1;
        }

        start_line := get_buffer_line(buffer, start_line_number);
        end_line := get_buffer_line(buffer, end_line_number);

        if line_1 < line_2 {
            if start_line.length
                start_cursor = clamp_normal_cursor(start_line, cursor_1);
            if end_line.length
                end_cursor = clamp_normal_cursor(end_line, cursor_2);
        }
        else {
            if start_line.length
                start_cursor = clamp_normal_cursor(start_line, cursor_2);
            if end_line.length
                end_cursor = clamp_normal_cursor(end_line, cursor_1);
        }

        end_exclusive := end_cursor;
        if include_end && end_line.length > 0 {
            end_exclusive = utf8_next_char(end_line, end_cursor);
        }

        current_line := start_line;
        line_number := start_line_number;
        while line_number++ <= end_line_number {
            if current_line == start_line {
                copy_string.length += current_line.length - start_cursor + 1;
            }
            else if current_line == end_line {
                copy_string.length += end_exclusive;
            }
            else {
                copy_string.length += current_line.length + 1;
            }

            current_line = current_line.next;
        }

        copy_string.data = allocate(copy_string.length);

        current_line = start_line;
        line_number = start_line_number;
        i: u32;
        while line_number++ <= end_line_number {
            if current_line == start_line {
                i = copy_line_into_buffer(copy_string.data, current_line, i, start_cursor);
                copy_string.data[i++] = '\n';
            }
            else if current_line == end_line {
                if end_exclusive > 0 {
                    i = copy_line_into_buffer(copy_string.data, current_line, i, 0, cast(s32, end_exclusive - 1));
                }
            }
            else {
                i = copy_line_into_buffer(copy_string.data, current_line, i);
                copy_string.data[i++] = '\n';
            }

            current_line = current_line.next;
        }
    }

    save_string_to_clipboard(copy_string, ClipboardMode.Normal);
}

u32 copy_line_into_buffer(u8* buffer, BufferLine* line, u32 index, u32 start = 0, s32 end = -1) {
    if end == -1 {
        end = line.length - 1;
    }

    if end < 0 || start > end return index;

    if end < line_buffer_length {
        copy_length := end - start + 1;
        memory_copy(buffer + index, line.data.data + start, copy_length);
        index += copy_length;
    }
    else {
        assert(line.child != null);

        start_line := start / line_buffer_length;

        // Copy from the parent line if specified
        if start_line == 0 {
            copy_length := line_buffer_length - start;
            memory_copy(buffer + index, line.data.data + start, copy_length);
            index += copy_length;
        }

        // Get the starting child line
        child := line.child;
        current_child := 1;
        while current_child < start_line {
            child = child.next;
            current_child++;
        }

        end_line := end / line_buffer_length;
        while current_child <= end_line {
            line_start_index := current_child * line_buffer_length;
            copy_start: u32 = 0;
            if start > line_start_index {
                copy_start = start - line_start_index;
            }

            line_end_index := (current_child + 1) * line_buffer_length - 1;
            copy_end: u32 = line_buffer_length - 1;
            if end < line_end_index {
                copy_end = end - line_start_index;
            }

            copy_length := copy_end - copy_start + 1;
            memory_copy(buffer + index, child.data.data + copy_start, copy_length);

            index += copy_length;

            child = child.next;
            current_child++;
        }
    }

    return index;
}

paste_by_cursor(bool before, u32 paste_count) {
    buffer_window, buffer := get_current_window_and_buffer();
    if buffer_window == null || buffer == null || buffer.read_only || buffer.hex_view {
        return;
    }

    buffer_window.line = clamp(buffer_window.line, 0, buffer.line_count - 1);
    if buffer_window.line < buffer.write_start_line return;
    paste_clipboard(buffer_window, buffer, before, false, paste_count, false);
}

paste_over_selected(u32 paste_count) {
    buffer_window, buffer := get_current_window_and_buffer();
    if buffer_window == null || buffer == null || buffer.read_only || buffer.hex_view {
        return;
    }

    switch edit_mode {
        case EditMode.VisualLine; {
            start_line, end_line := get_visual_start_and_end_lines(buffer_window);
            if start_line < buffer.write_start_line return;
            begin_change(buffer, start_line, end_line, buffer_window.cursor, buffer_window.line);
            delete_lines(buffer_window, buffer, start_line, end_line, false, false, false);
            paste_clipboard(buffer_window, buffer, true, true, paste_count, true);
        }
        case EditMode.Visual; {
            start_line, end_line := get_visual_start_and_end_lines(buffer_window);
            if start_line < buffer.write_start_line return;
            if clipboard.mode == ClipboardMode.Block {
                end_line += clipboard.value_lines - 1;
            }
            begin_change(buffer, start_line, end_line, buffer_window.cursor, buffer_window.line);

            delete_selected(false);
            line := get_buffer_line(buffer, buffer_window.line);
            paste_before := clipboard.mode != ClipboardMode.Lines;
            if clipboard.mode == ClipboardMode.Lines {
                add_new_line(buffer_window, buffer, line, false, true);
                buffer_window.line--;
            }
            else if line != null && buffer_window.cursor >= line.length {
                paste_before = false;
            }
            paste_clipboard(buffer_window, buffer, paste_before, false, paste_count, true, 1);
        }
        case EditMode.VisualBlock; {
            if clipboard.mode == ClipboardMode.Normal && clipboard.value_lines == 1 {
                start_line, end_line := get_visual_start_and_end_lines(buffer_window);
                if start_line < buffer.write_start_line return;
                start_column, end_column := get_visual_block_columns(buffer, buffer_window);

                begin_change(buffer, start_line, end_line, buffer_window.cursor, buffer_window.line);

                line := get_buffer_line(buffer, start_line);
                each _ in start_line..end_line {
                    if start_column < utf8_char_count(line) {
                        line_start := utf8_byte_at_column(line, start_column);
                        line_end := utf8_byte_at_column(line, end_column);
                        delete_from_line(line, line_start, line_end);
                        cursor := line_start;
                        each i in paste_count {
                            cursor = add_text_to_line(buffer_window, line, clipboard.value, cursor);
                        }
                    }
                    line = line.next;
                }

                record_change(buffer, start_line, end_line, buffer_window.cursor, buffer_window.line);
            }
            else {
                start_line, end_line := get_visual_start_and_end_lines(buffer_window);
                begin_change(buffer, start_line, end_line, buffer_window.cursor, buffer_window.line);
                delete_selected(false);
                buffer_window.line = start_line;
                line := get_buffer_line(buffer, buffer_window.line);
                paste_before := clipboard.mode != ClipboardMode.Lines;
                if paste_before && line != null && buffer_window.cursor >= line.length {
                    paste_before = false;
                }

                paste_clipboard(buffer_window, buffer, paste_before, false, paste_count, true, end_line - start_line);
            }
        }
    }
}

paste_clipboard(BufferWindow* buffer_window, Buffer* buffer, bool before, bool over_lines, u32 paste_count, bool change_recorded, u32 additional_lines_to_record = 0) {
    if clipboard.value.length == 0 return;

    recording_start_line, recording_end_line := buffer_window.line;
    line := get_buffer_line(buffer, buffer_window.line);

    clipboard_lines: Array<string>[clipboard.value_lines];
    current_line := 0;
    clipboard_lines[current_line] = { length = 0; data = clipboard.value.data; }
    each i in clipboard.value.length {
        char := clipboard.value[i];
        if char == '\n' {
            current_line++;
            if current_line < clipboard_lines.length {
                clipboard_lines[current_line] = {
                    length = 0;
                    data = clipboard.value.data + i + 1;
                }
            }
        }
        else if char != '\r' {
            clipboard_lines[current_line].length++;
        }
    }

    switch clipboard.mode {
        case ClipboardMode.Normal; {
            if !change_recorded {
                begin_change(buffer, buffer_window.line, buffer_window.line, buffer_window.cursor, buffer_window.line);
            }

            if clipboard_lines.length == 1 {
                clipboard_line := clipboard_lines[0];
                start_cursor: u32;
                if line.length {
                    buffer_window.cursor = clamp_normal_cursor(line, buffer_window.cursor);
                    start_cursor = buffer_window.cursor;
                    if !before start_cursor = utf8_next_char(line, start_cursor);
                }

                each i in paste_count {
                    start_cursor = add_text_to_line(buffer_window, line, clipboard_line, start_cursor);
                }
                buffer_window.cursor = utf8_prev_char(line, start_cursor);
            }
            else {
                if line.length {
                    buffer_window.cursor = clamp_normal_cursor(line, buffer_window.cursor);
                    if !before buffer_window.cursor = utf8_next_char(line, buffer_window.cursor);
                    start_cursor := buffer_window.cursor;

                    end_line := add_new_line(buffer_window, buffer, line, false, true);

                    last_line := paste_lines(buffer_window, buffer, line, clipboard_lines, paste_count, start_cursor, true);

                    if last_line.length
                        buffer_window.cursor = utf8_prev_char(last_line, cast(u32, last_line.length));
                    else
                        buffer_window.cursor = 0;

                    merge_lines(buffer, last_line, end_line, last_line.length, 0, false);
                    buffer_window.line--;
                }
                else {
                    last_line := paste_lines(buffer_window, buffer, line, clipboard_lines, paste_count, wrap = true);
                    if last_line.length
                        buffer_window.cursor = utf8_prev_char(last_line, cast(u32, last_line.length));
                    else
                        buffer_window.cursor = 0;
                }

                recording_end_line = buffer_window.line;
                if edit_mode == EditMode.VisualBlock {
                    recording_end_line += additional_lines_to_record;
                }
                adjust_start_line(buffer_window);
            }
        }
        case ClipboardMode.Lines; {
            if !change_recorded {
                begin_change(buffer, -1, 0, buffer_window.cursor, buffer_window.line);
            }
            if !over_lines {
                if !before && edit_mode == EditMode.Normal {
                    recording_start_line++;
                }
                line = add_new_line(buffer_window, buffer, line, before, false);
            }
            paste_lines(buffer_window, buffer, line, clipboard_lines, paste_count);
            recording_end_line = buffer_window.line + additional_lines_to_record;
        }
        case ClipboardMode.Block; {
            if over_lines {
                paste_lines(buffer_window, buffer, line, clipboard_lines, paste_count);
                recording_end_line = buffer_window.line;
            }
            else {
                if line.length {
                    buffer_window.cursor = clamp_normal_cursor(line, buffer_window.cursor);
                    if !before buffer_window.cursor = utf8_next_char(line, buffer_window.cursor);
                }

                target_column := utf8_column_at_byte(line, buffer_window.cursor);
                recording_end_line += clipboard_lines.length - 1;

                if !change_recorded {
                    end_line := clamp(recording_end_line, 0, buffer.line_count - 1);
                    begin_change(buffer, recording_start_line, end_line, buffer_window.cursor, buffer_window.line);
                }

                each clipboard_line, i in clipboard_lines {
                    char_count := utf8_char_count(line);
                    cursor: u32;
                    if target_column > char_count {
                        cursor = cast(u32, line.length) + (target_column - char_count);
                    }
                    else {
                        cursor = utf8_byte_at_column(line, target_column);
                    }
                    each paste in paste_count {
                        cursor = add_text_to_line(buffer_window, line, clipboard_line, cursor, true);
                    }

                    if line.next {
                        line = line.next;
                    }
                    else if i < clipboard_lines.length - 1 {
                        line = add_new_line(buffer_window, buffer, line, false, false);
                    }
                }
            }
        }
    }

    record_change(buffer, recording_start_line, recording_end_line, buffer_window.cursor, buffer_window.line);

    calculate_line_digits(buffer);
    adjust_start_line(buffer_window);
}

BufferLine* paste_lines(BufferWindow* buffer_window, Buffer* buffer, BufferLine* line, Array<string> clipboard_lines, u32 paste_count, u32 cursor = 0, bool wrap = false) {
    each paste in paste_count {
        each clipboard_line, i in clipboard_lines {
            add_text_to_line(buffer_window, line, clipboard_line, cursor);
            cursor = 0;

            if i < clipboard_lines.length - 1 {
                line = add_new_line(buffer_window, buffer, line, false, false);
            }
        }

        if paste < paste_count - 1 {
            if wrap {
                cursor = line.length;
            }
            else {
                line = add_new_line(buffer_window, buffer, line, false, false);
            }
        }
    }

    return line;
}

// Insert mode functions
start_insert_mode(bool allow_eol, s32 change = 0) {
    buffer_window, buffer := get_current_window_and_buffer();
    if buffer_window == null || buffer == null || buffer.read_only || buffer.hex_view {
        return;
    }

    buffer_window.line = clamp(buffer_window.line, 0, buffer.line_count - 1);
    if buffer_window.line < buffer.write_start_line {
        edit_mode = EditMode.Normal;
        return;
    }

    reset_key_command();
    reset_post_movement_command();
    edit_mode = EditMode.Insert;

    line := get_buffer_line(buffer, buffer_window.line);

    if line.length == 0 {
        buffer_window.cursor = 0;
    }
    else {
        cursor: u32;
        if buffer_window.cursor >= line.length {
            if allow_eol {
                cursor = cast(u32, line.length);
            }
            else {
                cursor = utf8_prev_char(line, cast(u32, line.length));
            }
        }
        else {
            cursor = utf8_align_cursor(line, buffer_window.cursor);
        }

        if change > 0 {
            each _ in cast(u32, change) {
                if cursor >= line.length break;
                cursor = utf8_next_char(line, cursor);
            }
        }
        else if change < 0 {
            each _ in cast(u32, -change) {
                if cursor == 0 break;
                cursor = utf8_prev_char(line, cursor);
            }
        }

        if !allow_eol && cursor >= line.length {
            cursor = utf8_prev_char(line, cast(u32, line.length));
        }

        buffer_window.cursor = cursor;
    }

    begin_insert_mode_change(line, buffer_window.line, buffer_window.cursor);
}

end_insert_mode() {
    buffer_window, buffer := get_current_window_and_buffer();
    if buffer_window == null || buffer == null || buffer.read_only || buffer.hex_view {
        return;
    }

    record_insert_mode_change(buffer, buffer_window.line, buffer_window.cursor);
}

BufferLine* add_text_to_end_of_buffer(Buffer* buffer, string value, bool parse_escape_codes, BufferLineFlags line_flags = BufferLineFlags.None) {
    line := get_buffer_line(buffer, buffer.line_count - 1);
    text: string;
    tab := create_empty_string(settings.tab_size);

    line.flags = line_flags;

    each i in value.length {
        char := value[i];
        if buffer.escape_code_parse_state.parsing {
            if buffer.escape_code_parse_state.needs_open_bracket {
                if char == '[' {
                    buffer.escape_code_parse_state.needs_open_bracket = false;
                }
                else {
                    buffer.escape_code_parse_state.parsing = false;
                }
            }
            else if char == ';' {
                interpret_escape_code(&buffer.escape_code_parse_state);
            }
            else if char >= '0' && char <= '9' {
                buffer.escape_code_parse_state.current_code *= 10;
                buffer.escape_code_parse_state.current_code += char - '0';
            }
            else if char == 'm' {
                interpret_escape_code(&buffer.escape_code_parse_state);

                escape_code := new<EscapeCode>();
                escape_code.line = buffer.line_count;
                escape_code.column = line.length;
                if buffer.escape_code_parse_state.reset {
                    escape_code.reset = true;
                }
                else {
                    if buffer.escape_code_parse_state.foreground_color.w {
                        escape_code.foreground_color = buffer.escape_code_parse_state.foreground_color;
                    }
                    if buffer.escape_code_parse_state.background_color.w {
                        escape_code.background_color = buffer.escape_code_parse_state.background_color;
                    }
                }

                if buffer.last_escape_code {
                    buffer.last_escape_code.next = escape_code;
                }
                else if buffer.escape_codes {
                    current_escape_code := buffer.escape_codes;
                    while current_escape_code.next {
                        current_escape_code = current_escape_code.next;
                    }

                    current_escape_code.next = escape_code;
                }
                else {
                    buffer.escape_codes = escape_code;
                }
                buffer.last_escape_code = escape_code;

                buffer.escape_code_parse_state.parsing = false;
            }
            else {
                buffer.escape_code_parse_state.parsing = false;
            }
        }
        else if char == 0x1B {
            if text.length {
                add_text_to_line(null, line, text, line.length);
                text.length = 0;
            }

            buffer.escape_code_parse_state = {
                parsing = true;
                needs_open_bracket = true;
                reset = false;
                current_code = 0;
                foreground_color = { x = 0.0; y = 0.0; z = 0.0; w = 0.0; }
                background_color = { x = 0.0; y = 0.0; z = 0.0; w = 0.0; }
            }
        }
        else if char == '\n' {
            if text.length {
                add_text_to_line(null, line, text, line.length);
            }

            line = add_new_line(null, buffer, line, false, false);
            line.flags = line_flags;

            text = { length = 0; data = value.data + i + 1; }
        }
        else if char == '\t' {
            if text.length {
                add_text_to_line(null, line, text, line.length);
            }

            add_text_to_line(null, line, tab, line.length);
            text = { length = 0; data = value.data + i + 1; }
        }
        else if char != '\r' {
            if text.length == 0 {
                text.data = value.data + i;
            }
            text.length++;
        }
    }

    if text.length {
        add_text_to_line(null, line, text, line.length);
    }

    calculate_line_digits(buffer);

    return line;
}

u32 add_text_lines_to_buffer(Buffer* buffer, BufferLine* line, string value) {
    lines: u32;
    text: string;
    tab := create_empty_string(settings.tab_size);

    each i in value.length {
        char := value[i];
        if char == '\n' {
            if text.length {
                add_text_to_line(null, line, text, line.length);
            }

            line = add_new_line(null, buffer, line, false, false);
            text = { length = 0; data = value.data + i + 1; }
            lines++;
        }
        else if char == '\t' {
            if text.length {
                add_text_to_line(null, line, text, line.length);
            }

            add_text_to_line(null, line, tab, line.length);
            text = { length = 0; data = value.data + i + 1; }
        }
        else if char != '\r' {
            if text.length == 0 {
                text.data = value.data + i;
            }
            text.length++;
        }
    }

    if text.length {
        add_text_to_line(null, line, text, line.length);
    }

    return lines;
}

interpret_escape_code(EscapeCodeParseState* state) {
    code := state.current_code;

    if code == 0 {
        state.reset = true;
        state.foreground_color = vec4();
        state.background_color = vec4();
    }
    else {
        state.reset = false;

        switch code {
            // Foregrounds
            case 30; state.foreground_color = vec4(0.0, 0.0, 0.0, 1.0);
            case 31; state.foreground_color = vec4(0.5, 0.0, 0.0, 1.0);
            case 32; state.foreground_color = vec4(0.0, 0.5, 0.0, 1.0);
            case 33; state.foreground_color = vec4(0.5, 5.0, 0.0, 1.0);
            case 34; state.foreground_color = vec4(0.0, 0.0, 1.0, 1.0);
            case 35; state.foreground_color = vec4(0.5, 0.0, 0.5, 1.0);
            case 36; state.foreground_color = vec4(0.0, 0.5, 0.5, 1.0);
            case 37; state.foreground_color = vec4(0.75, 0.75, 0.75, 1.0);
            case 90; state.foreground_color = vec4(0.5, 0.5, 0.5, 1.0);
            case 91; state.foreground_color = vec4(1.0, 0.0, 0.0, 1.0);
            case 92; state.foreground_color = vec4(0.0, 1.0, 0.0, 1.0);
            case 93; state.foreground_color = vec4(1.0, 1.0, 0.0, 1.0);
            case 94; state.foreground_color = vec4(0.0, 0.0, 1.0, 1.0);
            case 95; state.foreground_color = vec4(1.0, 0.0, 1.0, 1.0);
            case 96; state.foreground_color = vec4(0.0, 1.0, 1.0, 1.0);
            case 97; state.foreground_color = vec4(1.0, 1.0, 1.0, 1.0);
            // Backgrounds
            case 40;  state.background_color = vec4(0.0, 0.0, 0.0, 1.0);
            case 41;  state.background_color = vec4(0.5, 0.0, 0.0, 1.0);
            case 42;  state.background_color = vec4(0.0, 0.5, 0.0, 1.0);
            case 43;  state.background_color = vec4(0.5, 5.0, 0.0, 1.0);
            case 44;  state.background_color = vec4(0.0, 0.0, 1.0, 1.0);
            case 45;  state.background_color = vec4(0.5, 0.0, 0.5, 1.0);
            case 46;  state.background_color = vec4(0.0, 0.5, 0.5, 1.0);
            case 47;  state.background_color = vec4(0.75, 0.75, 0.75, 1.0);
            case 100; state.background_color = vec4(0.5, 0.5, 0.5, 1.0);
            case 101; state.background_color = vec4(1.0, 0.0, 0.0, 1.0);
            case 102; state.background_color = vec4(0.0, 1.0, 0.0, 1.0);
            case 103; state.background_color = vec4(1.0, 1.0, 0.0, 1.0);
            case 104; state.background_color = vec4(0.0, 0.0, 1.0, 1.0);
            case 105; state.background_color = vec4(1.0, 0.0, 1.0, 1.0);
            case 106; state.background_color = vec4(0.0, 1.0, 1.0, 1.0);
            case 107; state.background_color = vec4(1.0, 1.0, 1.0, 1.0);
        }
    }

    state.current_code = 0;
}

add_text_to_line(string text) {
    buffer_window, buffer := get_current_window_and_buffer();
    if buffer_window == null || buffer == null || buffer.read_only || buffer.hex_view || buffer_window.line < buffer.write_start_line {
        return;
    }

    line := get_buffer_line(buffer, buffer_window.line);
    buffer_window.cursor = add_text_to_line(buffer_window, line, text, buffer_window.cursor);
}

u32 add_text_to_line(BufferWindow* buffer_window, BufferLine* line, string text, u32 cursor = 0, bool fill = false, bool clear = false) {
    max_chars := get_max_chars_per_line(buffer_window);
    original_char_count := utf8_char_count(line);

    defer {
        if buffer_window != null {
            invalidate_syntax_cache(get_buffer_from_window(buffer_window), buffer_window.line);
            new_char_count := utf8_char_count(line);
            if original_char_count < new_char_count &&
                calculate_rendered_lines(max_chars, original_char_count) < calculate_rendered_lines(max_chars, new_char_count) {
                adjust_start_line(buffer_window);
            }
        }
    }

    if clear {
        delete_from_line(line, 0, line.length - 1);
        add_text_to_end_of_line(line, text);

        return text.length;
    }

    if fill && cursor > line.length {
        fill_string := create_empty_string(cursor - line.length);
        add_text_to_end_of_line(line, fill_string);
    }

    new_cursor: u32;
    if line.length <= cursor {
        new_cursor = add_text_to_end_of_line(line, text);
    }
    else {
        new_length := line.length + text.length;
        if new_length <= line_buffer_length {
            each i in line.length - cursor {
                line.data[line.length + text.length - 1 - i] = line.data[line.length - 1 - i];
            }

            memory_copy(line.data.data + cursor, text.data, text.length);
        }
        else {
            // Allocate the additional blocks needed
            if line.child == null {
                line.child = allocate_line(line);
            }

            child := line.child;
            start_index := line_buffer_length;
            while start_index < new_length {
                remaining_length := new_length - start_index;
                if remaining_length <= line_buffer_length {
                    child.length = remaining_length;
                }
                else {
                    child.length = line_buffer_length;
                    if child.next == null {
                        child.next = allocate_line(line, child);
                    }
                }

                start_index += line_buffer_length;
                child = child.next;
            }

            // Move the existing line chars to the new position in O(L) chunk steps
            remaining := line.length - cursor;
            if remaining > 0 {
                source_chunk, source_offset := locate_line_chunk(line, line.length - 1);
                destination_chunk, destination_offset := locate_line_chunk(line, new_length - 1);
                while remaining > 0 {
                    source_available: u64 = source_offset + 1;
                    destination_available: u64 = destination_offset + 1;
                    step := remaining;
                    if source_available < step step = source_available;
                    if destination_available < step step = destination_available;

                    source_start := source_offset + 1 - step;
                    destination_start := destination_offset + 1 - step;
                    if source_chunk == destination_chunk {
                        each k in step {
                            destination_chunk.data[destination_offset - k] = source_chunk.data[source_offset - k];
                        }
                    }
                    else {
                        memory_copy(destination_chunk.data.data + destination_start, source_chunk.data.data + source_start, step);
                    }

                    remaining -= step;
                    if remaining == 0 break;

                    if source_start == 0 {
                        source_chunk = previous_line_chunk(line, source_chunk);
                        source_offset = line_buffer_length - 1;
                    }
                    else {
                        source_offset = cast(u32, source_start - 1);
                    }

                    if destination_start == 0 {
                        destination_chunk = previous_line_chunk(line, destination_chunk);
                        destination_offset = line_buffer_length - 1;
                    }
                    else {
                        destination_offset = cast(u32, destination_start - 1);
                    }
                }
            }

            // Insert the new text in O(text.length) chunk copies
            text_remaining := text.length;
            text_position: u64 = 0;
            if text_remaining > 0 {
                destination_chunk, destination_offset := locate_line_chunk(line, cursor);
                while text_remaining > 0 {
                    destination_available: u64 = line_buffer_length - destination_offset;
                    step := text_remaining;
                    if destination_available < step step = destination_available;

                    memory_copy(destination_chunk.data.data + destination_offset, text.data + text_position, step);
                    text_position += step;
                    text_remaining -= step;
                    if text_remaining == 0 break;

                    destination_chunk = next_line_chunk(line, destination_chunk);
                    destination_offset = 0;
                }
            }
        }

        line.length = new_length;
        new_cursor = cursor + text.length;
    }

    return new_cursor;
}

u32 add_text_to_end_of_line(BufferLine* line, u8* data, u32 length) {
    line_string: string = { length = length; data = data; }
    return add_text_to_end_of_line(line, line_string);
}

u32 add_text_to_end_of_line(BufferLine* line, string text) {
    new_length := line.length + text.length;
    if new_length <= line_buffer_length {
        memory_copy(line.data.data + line.length, text.data, text.length);
    }
    else {
        current_child := line.length / line_buffer_length;

        text_start_index := 0;
        remaining := text.length;

        if line.length < line_buffer_length {
            copy_length := line_buffer_length - line.length;
            memory_copy(line.data.data + line.length, text.data, copy_length);
            text_start_index += copy_length;
            remaining -= copy_length;
        }

        if line.child == null {
            line.child = allocate_line(line);
        }

        child := line.child;
        while true {
            if child.length + remaining <= line_buffer_length {
                memory_copy(child.data.data + child.length, text.data + text_start_index, remaining);
                child.length += remaining;
                free_child_lines(child.next);
                child.next = null;
                break;
            }

            copy_length := line_buffer_length - child.length;
            memory_copy(child.data.data + child.length, text.data + text_start_index, copy_length);
            child.length = line_buffer_length;
            text_start_index += copy_length;
            remaining -= copy_length;

            if child.next == null {
                child.next = allocate_line(line, child);
            }

            child = child.next;
        }
    }

    line.length = new_length;
    return new_length;
}

// Block insert mode
struct BlockInsertData {
    start_line: u32;
    end_line: u32;
}

block_insert_data: BlockInsertData;

init_block_insert_mode() {
    buffer_window, buffer := get_current_window_and_buffer();
    if buffer_window == null || buffer == null || buffer.read_only || buffer.hex_view {
        return;
    }

    block_insert_data.start_line, block_insert_data.end_line = get_visual_start_and_end_lines(buffer_window);
    if block_insert_data.start_line < buffer.write_start_line return;

    begin_block_insert_mode_change(buffer, block_insert_data.start_line, block_insert_data.end_line, buffer_window.cursor, buffer_window.line);
}

start_block_insert_mode() {
    buffer_window, buffer := get_current_window_and_buffer();
    if buffer_window == null || buffer == null || buffer.read_only || buffer.hex_view || block_insert_data.start_line < buffer.write_start_line {
        return;
    }

    reset_key_command();
    reset_post_movement_command();
    edit_mode = EditMode.BlockInsert;

    buffer_window.line = block_insert_data.start_line;

    if block_insert_data.start_line == block_insert_data.end_line {
        edit_mode = EditMode.Insert;
    }
}

add_text_to_block(string text) {
    buffer_window, buffer := get_current_window_and_buffer();
    if buffer_window == null || buffer == null || buffer.read_only || buffer.hex_view || block_insert_data.start_line < buffer.write_start_line {
        return;
    }

    line_number := block_insert_data.start_line;
    line := get_buffer_line(buffer, line_number);
    target_column := utf8_column_at_byte(line, buffer_window.cursor);

    new_cursor := buffer_window.cursor;
    while line != null && line_number <= block_insert_data.end_line {
        if target_column <= utf8_char_count(line) {
            line_cursor := utf8_byte_at_column(line, target_column);
            updated_cursor := add_text_to_line(buffer_window, line, text, line_cursor);
            if line_number == block_insert_data.start_line {
                new_cursor = updated_cursor;
            }
        }

        line = line.next;
        line_number++;
    }

    buffer_window.cursor = new_cursor;
    invalidate_syntax_cache(buffer, block_insert_data.start_line);
}

delete_from_cursor_block(bool back) {
    buffer_window, buffer := get_current_window_and_buffer();
    if buffer_window == null || buffer == null || buffer.read_only || buffer.hex_view || block_insert_data.start_line < buffer.write_start_line {
        return;
    }

    line_number := block_insert_data.start_line;
    line := get_buffer_line(buffer, line_number);
    target_column := utf8_column_at_byte(line, buffer_window.cursor);

    new_cursor := buffer_window.cursor;
    while line != null && line_number <= block_insert_data.end_line {
        if back {
            if target_column == 0 {
                edit_mode = EditMode.Insert;

                if line.previous != null && buffer_window.line > buffer.write_start_line {
                    update_insert_mode_change(buffer, buffer_window.line - 1, true);
                    buffer_window.cursor = line.previous.length;
                    merge_lines(buffer, line.previous, line, line.previous.length, 0, false);
                    buffer_window.line--;
                }
                break;
            }
            else if target_column <= utf8_char_count(line) {
                line_cursor := utf8_byte_at_column(line, target_column);
                delete_start := utf8_prev_char(line, line_cursor);
                updated_cursor := delete_from_line(line, delete_start, line_cursor, false);
                if line_number == block_insert_data.start_line {
                    new_cursor = updated_cursor;
                }
            }
        }
        else {
            char_count := utf8_char_count(line);
            if target_column == char_count && line_number == block_insert_data.start_line {
                edit_mode = EditMode.Insert;

                if line.next {
                    update_insert_mode_change(buffer, buffer_window.line, true);
                    merge_lines(buffer, line, line.next, line.length, 0, false);
                }
                break;
            }
            else if target_column < char_count {
                line_cursor := utf8_byte_at_column(line, target_column);
                delete_end := utf8_next_char(line, line_cursor);
                delete_from_line(line, line_cursor, delete_end, false);
            }
        }

        line = line.next;
        line_number++;
    }

    buffer_window.cursor = new_cursor;
    invalidate_syntax_cache(buffer, block_insert_data.start_line);
}

// Deletions
delete_lines(bool delete_all, bool record = false, bool inserting = false) {
    buffer_window, buffer := get_current_window_and_buffer();
    if buffer_window == null || buffer == null || buffer.read_only || buffer.hex_view {
        return;
    }

    buffer_window.line = clamp(buffer_window.line, 0, buffer.line_count - 1);

    start_line, end_line: u32;
    switch edit_mode {
        case EditMode.Normal; {
            start_line = buffer_window.line;
            end_line = buffer_window.line;
        }
        case EditMode.Visual;
        case EditMode.VisualLine;
        case EditMode.VisualBlock; {
            start_line, end_line = get_visual_start_and_end_lines(buffer_window);
        }
    }

    if start_line < buffer.write_start_line return;

    keep_write_start_line := delete_all && start_line == buffer.write_start_line && end_line >= buffer.line_count - 1;
    if keep_write_start_line {
        delete_all = false;
    }

    if inserting {
        begin_insert_mode_change(buffer, start_line, end_line, buffer_window.cursor, buffer_window.line);
    }

    if record {
        begin_change(buffer, start_line, end_line, buffer_window.cursor, buffer_window.line);
    }

    delete_lines(buffer_window, buffer, start_line, end_line, delete_all, indent = !keep_write_start_line);

    if record {
        if keep_write_start_line {
            record_change(buffer, start_line, start_line, buffer_window.cursor, buffer_window.line);
        }
        else {
            record_change(buffer, -1, 0, buffer_window.cursor, buffer_window.line);
        }
    }
}

delete_lines(u32 line_1, u32 line_2, bool delete_all, bool record = false, bool inserting = false) {
    buffer_window, buffer := get_current_window_and_buffer();
    if buffer_window == null || buffer == null || buffer.read_only || buffer.hex_view {
        return;
    }

    start_line, end_line: u32;
    if line_1 > line_2 {
        start_line = line_2;
        end_line = line_1;
    }
    else {
        start_line = line_1;
        end_line = line_2;
    }

    if start_line < buffer.write_start_line return;

    keep_write_start_line := delete_all && start_line == buffer.write_start_line && end_line >= buffer.line_count - 1;
    if keep_write_start_line {
        delete_all = false;
    }

    if inserting {
        begin_insert_mode_change(buffer, start_line, end_line, buffer_window.cursor, buffer_window.line);
    }

    if record {
        begin_change(buffer, start_line, end_line, buffer_window.cursor, buffer_window.line);
    }

    delete_lines(buffer_window, buffer, start_line, end_line, delete_all, indent = !keep_write_start_line);

    if record {
        if keep_write_start_line {
            record_change(buffer, start_line, start_line, buffer_window.cursor, buffer_window.line);
        }
        else {
            record_change(buffer, -1, 0, buffer_window.cursor, buffer_window.line);
        }
    }
}

delete_lines_in_range(Buffer* buffer, BufferLine* line, u32 count, bool delete_all = false) {
    if count == 0 && !delete_all return;

    start := line;
    new_next := line.next;

    each i in count {
        if new_next == null
            break;

        next := new_next.next;
        free_line_and_children(new_next);
        new_next = next;
        buffer.line_count--;
    }

    if delete_all {
        if start.previous == null {
            if new_next {
                buffer.lines = new_next;
                new_next.previous = null;
            }
            else {
                start.length = 0;
                start.next = null;
                buffer.line_count = 1;
                buffer.last_line = start;
                mark_buffer_changed(buffer);
                return;
            }
        }
        else {
            start.previous.next = new_next;
            if new_next {
                new_next.previous = start.previous;
            }
            else {
                buffer.last_line = start.previous;
            }
        }

        free_line_and_children(start);
        buffer.line_count--;
    }
    else {
        start.next = new_next;
        if new_next {
            new_next.previous = start;
        }
        else {
            buffer.last_line = start;
        }
    }

    mark_buffer_changed(buffer);
}

delete_selected(bool copy = true, bool record = false, bool inserting = false) {
    buffer_window, buffer := get_current_window_and_buffer();
    if buffer_window == null || buffer == null || buffer.read_only || buffer.hex_view {
        return;
    }

    buffer_window.line = clamp(buffer_window.line, 0, buffer.line_count - 1);

    switch edit_mode {
        case EditMode.Normal; {
            if buffer_window.line < buffer.write_start_line return;
            copy_string: string;
            line := get_buffer_line(buffer, buffer_window.line);

            if inserting {
                begin_insert_mode_change(line, buffer_window.line, buffer_window.cursor);
            }

            if record {
                begin_line_change(line, buffer_window.line, buffer_window.cursor);
            }

            if line.length {
                cursor := clamp_normal_cursor(line, buffer_window.cursor);
                char_end := utf8_next_char(line, cursor);
                if copy {
                    char_length := char_end - cursor;
                    copy_string = { length = char_length; data = allocate(char_length); }
                    copy_line_into_buffer(copy_string.data, line, 0, cursor, cast(s32, char_end - 1));
                }

                buffer_window.cursor = delete_from_line(line, cursor, char_end, false);
            }
            else {
                buffer_window.cursor = 0;
            }

            if record {
                record_line_change(buffer, line, buffer_window.line, buffer_window.cursor);
            }

            if copy {
                set_clipboard(copy_string);
            }
        }
        case EditMode.Visual; {
            delete_selected(buffer_window, buffer, buffer_window.line, buffer_window.cursor, visual_mode_data.line, visual_mode_data.cursor, true, copy, record, inserting);
        }
        case EditMode.VisualBlock; {
            start_line, end_line := get_visual_start_and_end_lines(buffer_window);
            if start_line < buffer.write_start_line return;
            start_column, end_column := get_visual_block_columns(buffer, buffer_window);

            if record {
                begin_change(buffer, start_line, end_line, buffer_window.cursor, buffer_window.line);
            }

            if copy {
                copy_block(buffer, start_line, start_column, end_line, end_column);
            }

            line := get_buffer_line(buffer, start_line);
            new_cursor: u32;
            each line_index in start_line..end_line {
                if start_column < utf8_char_count(line) {
                    line_start := utf8_byte_at_column(line, start_column);
                    line_end := utf8_byte_at_column(line, end_column);
                    deleted_cursor := delete_from_line(line, line_start, line_end);
                    if line_index == start_line {
                        new_cursor = deleted_cursor;
                    }
                }
                line = line.next;
            }

            buffer_window.cursor = new_cursor;

            if record {
                record_change(buffer, start_line, end_line, buffer_window.cursor, buffer_window.line);
            }
        }
    }
}

delete_selected(u32 line_1, u32 cursor_1, u32 line_2, u32 cursor_2, bool delete_end_cursor, bool record = false, bool inserting = false) {
    buffer_window, buffer := get_current_window_and_buffer();
    if buffer_window == null || buffer == null || buffer.read_only || buffer.hex_view {
        return;
    }

    delete_selected(buffer_window, buffer, line_1, cursor_1, line_2, cursor_2, delete_end_cursor, true, record, inserting);
}

delete_selected(BufferWindow* buffer_window, Buffer* buffer, u32 line_1, u32 cursor_1, u32 line_2, u32 cursor_2, bool delete_end_cursor, bool copy, bool record, bool inserting) {
    if line_1 < buffer.write_start_line || line_2 < buffer.write_start_line return;

    if copy {
        copy_selected(buffer_window, buffer, line_1, cursor_1, line_2, cursor_2, delete_end_cursor);
    }

    if line_1 == line_2 {
        line := get_buffer_line(buffer, line_1);

        if inserting {
            begin_insert_mode_change(line, buffer_window.line, buffer_window.cursor);
        }

        if record {
            begin_line_change(line, line_1, buffer_window.cursor, buffer_window.line);
        }

        start_cursor, end_cursor: u32;
        if cursor_1 > cursor_2 {
            start_cursor = cursor_2;
            end_cursor = cursor_1;
        }
        else {
            start_cursor = cursor_1;
            end_cursor = cursor_2;
        }
        buffer_window.cursor = delete_from_line(line, start_cursor, end_cursor, delete_end_cursor);

        if record {
            record_line_change(buffer, line, line_1, buffer_window.cursor, buffer_window.line);
        }
    }
    else {
        start_line_number, start_cursor, end_line_number, end_cursor: u32;
        if line_1 < line_2 {
            start_line_number = line_1;
            end_line_number = line_2;
        }
        else {
            start_line_number = line_2;
            end_line_number = line_1;
        }

        if inserting {
            begin_insert_mode_change(buffer, start_line_number, end_line_number, buffer_window.cursor, buffer_window.line);
        }

        if record {
            begin_change(buffer, start_line_number, end_line_number, buffer_window.cursor, buffer_window.line);
        }

        start_line := get_buffer_line(buffer, start_line_number);
        end_line := get_buffer_line(buffer, end_line_number);

        if line_1 < line_2 {
            if start_line.length
                start_cursor = clamp(cursor_1, 0, start_line.length);
            if end_line.length
                end_cursor = clamp(cursor_2, 0, end_line.length);
        }
        else {
            if start_line.length
                start_cursor = clamp(cursor_2, 0, start_line.length);
            if end_line.length
                end_cursor = clamp(cursor_1, 0, end_line.length);
        }

        merge_lines(buffer, start_line, end_line, start_cursor, end_cursor, delete_end_cursor);
        buffer_window.line = start_line_number;
        buffer_window.cursor = start_cursor;

        adjust_start_line(buffer_window);

        if record {
            record_change(buffer, start_line_number, start_line_number, buffer_window.cursor, buffer_window.line);
        }
    }
}

clear_remaining_line(bool record = false, bool inserting = false) {
    buffer_window, buffer := get_current_window_and_buffer();
    if buffer_window == null || buffer == null || buffer.read_only || buffer.hex_view {
        return;
    }

    buffer_window.line = clamp(buffer_window.line, 0, buffer.line_count - 1);
    if buffer_window.line < buffer.write_start_line return;
    line := get_buffer_line(buffer, buffer_window.line);

    delete_selected(buffer_window, buffer, buffer_window.line, buffer_window.cursor, buffer_window.line, line.length - 1, true, true, true, inserting);
}

delete_from_cursor(bool back) {
    buffer_window, buffer := get_current_window_and_buffer();
    if buffer_window == null || buffer == null || buffer.read_only || buffer.hex_view || buffer_window.line < buffer.write_start_line {
        return;
    }

    line := get_buffer_line(buffer, buffer_window.line);

    if back {
        cursor := clamp(buffer_window.cursor, 0, line.length);
        if cursor == 0 {
            if line.previous != null && buffer_window.line > buffer.write_start_line {
                update_insert_mode_change(buffer, buffer_window.line - 1, true);
                buffer_window.cursor = line.previous.length;
                merge_lines(buffer, line.previous, line, line.previous.length, 0, false);
                buffer_window.line--;
            }
        }
        else {
            delete_start: u32;
            if is_whitespace_before_cursor(line, cursor) {
                delete_length := cursor % settings.tab_size;
                if delete_length == 0 {
                    delete_length = settings.tab_size;
                }
                delete_start = cursor - delete_length;
            }
            else {
                delete_start = utf8_prev_char(line, cursor);
            }

            buffer_window.cursor = delete_from_line(line, delete_start, cursor, false);
            invalidate_syntax_cache(buffer, buffer_window.line);
        }
    }
    else {
        cursor := clamp(buffer_window.cursor, 0, line.length);
        if cursor == line.length {
            if line.next {
                update_insert_mode_change(buffer, buffer_window.line, true);
                buffer_window.cursor = cursor;
                merge_lines(buffer, line, line.next, line.length, 0, false);
            }
        }
        else {
            delete_end := utf8_next_char(line, cursor);
            delete_from_line(line, cursor, delete_end, false);
            invalidate_syntax_cache(buffer, buffer_window.line);
        }
    }
}

delete_cursor(bool back, u32 cursor_changes) {
    buffer_window, buffer := get_current_window_and_buffer();
    if buffer_window == null || buffer == null || buffer.read_only || buffer.hex_view {
        return;
    }

    buffer_window.line = clamp(buffer_window.line, 0, buffer.line_count - 1);
    if buffer_window.line < buffer.write_start_line return;
    line := get_buffer_line(buffer, buffer_window.line);
    begin_line_change(line, buffer_window.line, buffer_window.cursor);

    copy_string: string;

    if line.length == 0 {
        buffer_window.cursor = 0;
    }
    else {
        buffer_window.cursor = clamp_normal_cursor(line, buffer_window.cursor);

        start, end: u32;
        if back {
            end = buffer_window.cursor;
            start = end;
            each _ in cursor_changes {
                if start == 0 break;
                start = utf8_prev_char(line, start);
            }
        }
        else {
            start = buffer_window.cursor;
            end = start;
            each _ in cursor_changes {
                if end >= line.length break;
                end = utf8_next_char(line, end);
            }
        }

        length := end - start;
        if length {
            copy_string = {
                length = length;
                data = allocate(length);
            }

            each i in length {
                copy_string[i] = get_char(line, start + i);
            }
        }

        buffer_window.cursor = delete_from_line(line, start, end, false);
        if line.length > 0 && buffer_window.cursor >= line.length {
            buffer_window.cursor = utf8_prev_char(line, cast(u32, line.length));
        }
    }

    set_clipboard(copy_string);

    record_line_change(buffer, line, buffer_window.line, buffer_window.cursor);
}

bool is_whitespace_before_cursor(BufferLine* line, u32 cursor) {
    each i in cursor {
        char := get_char(line, i);
        if char != ' ' {
            return false;
        }
    }

    return true;
}

u32 delete_from_line(BufferLine* line, u32 start, u32 end, bool delete_end_cursor = true) {
    if line.length == 0 {
        return 0;
    }

    if start >= line.length {
        return line.length;
    }

    if end >= line.length {
        line.length = start;
    }
    else {
        if delete_end_cursor {
            end = utf8_next_char(line, end);
        }

        if end < line.length {
            remaining := line.length - end;
            source_chunk, source_offset := locate_line_chunk(line, end);
            destination_chunk, destination_offset := locate_line_chunk(line, start);
            while remaining > 0 {
                source_available: u64 = line_buffer_length - source_offset;
                destination_available: u64 = line_buffer_length - destination_offset;
                step := remaining;
                if source_available < step step = source_available;
                if destination_available < step step = destination_available;

                if source_chunk == destination_chunk {
                    each k in step {
                        destination_chunk.data[destination_offset + k] = source_chunk.data[source_offset + k];
                    }
                }
                else {
                    memory_copy(destination_chunk.data.data + destination_offset, source_chunk.data.data + source_offset, step);
                }

                remaining -= step;
                if remaining == 0 break;

                source_offset += cast(u32, step);
                if source_offset >= line_buffer_length {
                    source_chunk = next_line_chunk(line, source_chunk);
                    source_offset = 0;
                }

                destination_offset += cast(u32, step);
                if destination_offset >= line_buffer_length {
                    destination_chunk = next_line_chunk(line, destination_chunk);
                    destination_offset = 0;
                }
            }
        }

        line.length -= end - start;
    }

    // Free unused child lines
    if line.length <= line_buffer_length {
        if line.child {
            free_child_lines(line.child);
            line.child = null;
        }
    }
    else {
        index := line_buffer_length;
        child := line.child;
        while true {
            if index + line_buffer_length >= line.length {
                child.length = line.length - index;
                free_child_lines(child.next);
                child.next = null;
                break;
            }

            child.length = line_buffer_length;
            index += line_buffer_length;
            child = child.next;
        }
    }

    return start;
}

join_lines(u32 lines) {
    buffer_window, buffer := get_current_window_and_buffer();
    if buffer_window == null || buffer == null || buffer.read_only || buffer.hex_view {
        return;
    }

    buffer_window.line = clamp(buffer_window.line, 0, buffer.line_count - 1);

    start_line: u32;
    switch edit_mode {
        case EditMode.Normal; {
            start_line = buffer_window.line;
            if start_line < buffer.write_start_line return;
            if lines + start_line > buffer.line_count {
                lines = buffer.line_count - start_line;
            }
        }
        case EditMode.Visual;
        case EditMode.VisualLine;
        case EditMode.VisualBlock; {
            start, end := get_visual_start_and_end_lines(buffer_window);
            if start < buffer.write_start_line return;
            start_line = start;
            lines = end - start + 1;
            edit_mode = EditMode.Normal;
            buffer_window.line = start;
        }
    }

    begin_change(buffer, start_line, start_line + lines, buffer_window.cursor, buffer_window.line);

    line := get_buffer_line(buffer, start_line);
    while line.next != null && lines > 0 {
        merge_lines(buffer, line, line.next, line.length, 0, false, true);
        lines--;
    }

    record_line_change(buffer, line, start_line, buffer_window.cursor);
}

add_new_line(bool above, bool split = false, bool opening = false) {
    buffer_window, buffer := get_current_window_and_buffer();
    if buffer_window == null || buffer == null || buffer.read_only || buffer.hex_view {
        return;
    }

    buffer_window.line = clamp(buffer_window.line, 0, buffer.line_count - 1);
    if buffer_window.line < buffer.write_start_line return;

    if edit_mode == EditMode.Insert {
        if !above
            update_insert_mode_change(buffer, buffer_window.line + 1);
    }

    if edit_mode == EditMode.BlockInsert {
        edit_mode = EditMode.Insert;
    }

    line := get_buffer_line(buffer, buffer_window.line);

    if opening {
        begin_open_line_change(line, buffer_window.line, buffer_window.cursor, above);
    }

    new_line := add_new_line(buffer_window, buffer, line, above, split);
    if indent_line(buffer_window, buffer, new_line) && edit_mode == EditMode.Insert {
        update_insert_mode_change(buffer, buffer_window.line + 1);
    }

    calculate_line_digits(buffer);
    adjust_start_line(buffer_window);
}

BufferLine* add_new_line(BufferWindow* buffer_window, Buffer* buffer, BufferLine* line, bool above, bool split) {
    new_line := allocate_line();

    if above {
        if line.previous {
            line.previous.next = new_line;
            new_line.previous = line.previous;
            line.previous = new_line;
            new_line.next = line;
        }
        else {
            buffer.lines = new_line;
            new_line.next = line;
            line.previous = new_line;
        }
    }
    else {
        if split {
            assert(buffer_window != null);
            if buffer_window.cursor <= line.length {
                split_line(buffer_window, line, new_line, buffer_window.cursor);
                buffer_window.cursor = 0;
            }
        }
        if line.next {
            line.next.previous = new_line;
        }
        else {
            buffer.last_line = new_line;
        }
        new_line.previous = line;
        new_line.next = line.next;
        line.next = new_line;

        if buffer_window {
            buffer_window.line++;
        }
    }

    buffer.line_count++;
    mark_buffer_changed(buffer);

    return new_line;
}

BufferLine* add_new_line(BufferWindow* buffer_window, Buffer* buffer, BufferLine* line, u32 cursor) {
    new_line := allocate_line();

    split_line(buffer_window, line, new_line, cursor);

    if line.next {
        line.next.previous = new_line;
    }
    else {
        buffer.last_line = new_line;
    }
    new_line.previous = line;
    new_line.next = line.next;
    line.next = new_line;

    buffer.line_count++;
    mark_buffer_changed(buffer);
    return new_line;
}

split_line(BufferWindow* buffer_window, BufferLine* line, BufferLine* next, u32 cursor) {
    if cursor > line.length return;

    if line.length <= line_buffer_length {
        new_line_string: string = { length = line.length - cursor; data = line.data.data + cursor; }
        line.length = cursor;

        add_text_to_line(buffer_window, next, new_line_string);
    }
    else {
        next_cursor := 0;
        child := line.child;

        if cursor <= line_buffer_length {
            new_line_string: string = { length = line_buffer_length - cursor; data = line.data.data + cursor; }
            next_cursor = add_text_to_line(buffer_window, next, new_line_string);
            line.child = null;
        }

        i := line_buffer_length;

        while child {
            next_child := child.next;
            next_i := i + child.length;

            // The line can be freed
            if cursor <= i {
                new_line_string: string = { length = child.length; data = child.data.data; }
                next_cursor = add_text_to_line(buffer_window, next, new_line_string, next_cursor);

                free_line(child);
            }
            // The next children will be freed
            else if cursor <= next_i {
                start := cursor - i;
                new_line_string: string = { length = child.length - start; data = child.data.data + start; }
                next_cursor = add_text_to_line(buffer_window, next, new_line_string, next_cursor);

                child.length = start;
                child.next = null;
            }

            child = next_child;
            i = next_i;
        }

        line.length = cursor;
    }
}

change_indentation(bool indent, u32 indentations) {
    buffer_window, buffer := get_current_window_and_buffer();
    if buffer_window == null || buffer == null || buffer.read_only || buffer.hex_view {
        return;
    }

    buffer_window.line = clamp(buffer_window.line, 0, buffer.line_count - 1);

    start_line, end_line: u32;
    switch edit_mode {
        case EditMode.Normal; {
            start_line = buffer_window.line;
            end_line = buffer_window.line;
        }
        case EditMode.Visual;
        case EditMode.VisualLine;
        case EditMode.VisualBlock; {
            start_line, end_line = get_visual_start_and_end_lines(buffer_window);
        }
    }

    if start_line < buffer.write_start_line return;

    begin_change(buffer, start_line, end_line, buffer_window.cursor, buffer_window.line);

    line := get_buffer_line(buffer, start_line);
    indent_size := settings.tab_size * indentations;
    each _ in start_line..end_line {
        if line == null
            break;

        if indent {
            indent_line(buffer_window, line, indent_size);
        }
        else {
            available_whitespace: u32;
            while available_whitespace < line.length {
                char := get_char(line, available_whitespace);
                if char != ' '
                    break;

                available_whitespace++;
            }

            if available_whitespace {
                if available_whitespace < indent_size {
                    indent_size = available_whitespace;
                }

                delete_from_line(line, 0, indent_size, false);
            }
        }

        line = line.next;
    }

    record_change(buffer, start_line, end_line, buffer_window.cursor, buffer_window.line);
}

replace_characters(string replacement) {
    if replacement.length == 0 return;

    buffer_window, buffer := get_current_window_and_buffer();
    if buffer_window == null || buffer == null || buffer.read_only || buffer.hex_view {
        return;
    }

    buffer_window.line = clamp(buffer_window.line, 0, buffer.line_count - 1);

    record_start_line, record_end_line := buffer_window.line;
    if edit_mode != EditMode.Normal {
        record_start_line, record_end_line = get_visual_start_and_end_lines(buffer_window);
    }

    if record_start_line < buffer.write_start_line return;

    begin_change(buffer, record_start_line, record_end_line, buffer_window.cursor, buffer_window.line);

    switch edit_mode {
        case EditMode.Normal; {
            line := get_buffer_line(buffer, buffer_window.line);
            if line.length {
                buffer_window.cursor = clamp_normal_cursor(line, buffer_window.cursor);
                replace_characters_in_line(buffer_window, line, replacement, buffer_window.cursor, buffer_window.cursor);
            }
        }
        case EditMode.Visual; {
            if buffer_window.line == visual_mode_data.line {
                line := get_buffer_line(buffer, buffer_window.line);

                if line.length {
                    buffer_window.cursor = clamp_normal_cursor(line, buffer_window.cursor);
                    start_cursor, end_cursor := get_visual_start_and_end_cursors(buffer_window);
                    replace_characters_in_line(buffer_window, line, replacement, start_cursor, end_cursor);
                }
            }
            else {
                start_line_number, end_line_number := get_visual_start_and_end_lines(buffer_window);
                start_line := get_buffer_line(buffer, start_line_number);
                end_line := get_buffer_line(buffer, end_line_number);

                start_cursor, end_cursor: u32;
                if visual_mode_data.line > buffer_window.line {
                    if start_line.length
                        start_cursor = clamp_normal_cursor(start_line, buffer_window.cursor);
                    end_cursor = visual_mode_data.cursor;
                }
                else {
                    start_cursor = visual_mode_data.cursor;
                    if end_line.length
                        end_cursor = clamp_normal_cursor(end_line, buffer_window.cursor);
                }

                line_number := start_line_number;
                if start_line.length {
                    replace_characters_in_line(buffer_window, start_line, replacement, start_cursor, utf8_prev_char(start_line, cast(u32, start_line.length)));
                }
                start_line = start_line.next;
                line_number++;

                while line_number < end_line_number {
                    if start_line.length {
                        replace_characters_in_line(buffer_window, start_line, replacement, 0, utf8_prev_char(start_line, cast(u32, start_line.length)));
                    }
                    start_line = start_line.next;
                    line_number++;
                }

                if end_line.length {
                    replace_characters_in_line(buffer_window, end_line, replacement, 0, clamp_normal_cursor(end_line, end_cursor));
                }
            }
        }
        case EditMode.VisualLine; {
            start_line, end_line := get_visual_start_and_end_lines(buffer_window);
            line := get_buffer_line(buffer, start_line);

            while start_line <= end_line {
                if line.length {
                    replace_characters_in_line(buffer_window, line, replacement, 0, utf8_prev_char(line, cast(u32, line.length)));
                }
                line = line.next;
                start_line++;
            }
        }
        case EditMode.VisualBlock; {
            start_line, end_line := get_visual_start_and_end_lines(buffer_window);
            start_column, end_column := get_visual_block_columns(buffer, buffer_window);

            line := get_buffer_line(buffer, start_line);
            while start_line <= end_line {
                if start_column < utf8_char_count(line) {
                    line_start := utf8_byte_at_column(line, start_column);
                    line_end := utf8_byte_at_column(line, end_column);
                    replace_characters_in_line(buffer_window, line, replacement, line_start, line_end);
                }
                line = line.next;
                start_line++;
            }
        }
    }

    record_change(buffer, record_start_line, record_end_line, buffer_window.cursor, buffer_window.line);
}

replace_characters_in_line(BufferWindow* buffer_window, BufferLine* line, string replacement, u32 start, u32 end) {
    if line.length == 0 || start >= line.length return;

    start = utf8_align_cursor(line, start);
    end = clamp_normal_cursor(line, end);
    if start > end return;

    end_exclusive := utf8_next_char(line, end);

    char_count: u32 = 0;
    cursor := start;
    while cursor < end_exclusive {
        cursor = utf8_next_char(line, cursor);
        char_count++;
    }

    delete_from_line(line, start, end_exclusive, false);

    insert_cursor := start;
    each _ in char_count {
        insert_cursor = add_text_to_line(buffer_window, line, replacement, insert_cursor);
    }
}

// Event handlers
handle_buffer_scroll(ScrollDirection direction) {
    x, y := get_cursor_position();
    workspace := get_workspace();

    if workspace.left_window.displayed && (!workspace.right_window.displayed || x < 0.0) {
        scroll_buffer(workspace, workspace.left_window.buffer_window, direction == ScrollDirection.Up);
    }
    else if workspace.right_window.displayed && (!workspace.left_window.displayed || x > 0.0) {
        scroll_buffer(workspace, workspace.right_window.buffer_window, direction == ScrollDirection.Up);
    }
}

enum ScrollTo {
    Top;
    Middle;
    Bottom;
}

scroll_to_position(ScrollTo scroll_position) {
    buffer_window, buffer := get_current_window_and_buffer();
    if buffer_window == null || buffer == null || buffer.hex_view {
        return;
    }

    scroll_to_position(scroll_position, buffer_window, buffer);
}

scroll_to_position(ScrollTo scroll_position, BufferWindow* buffer_window, Buffer* buffer) {
    buffer_window.line = clamp(buffer_window.line, 0, buffer.line_count - 1);

    switch scroll_position {
        case ScrollTo.Top;
            buffer_window.start_line = buffer_window.line;
        case ScrollTo.Middle; {
            buffer_window.start_line = buffer_window.line;
            lines_to_offset, scroll_offset := determine_max_lines_and_scroll_offset(buffer_window);
            lines_to_offset /= 2;
            max_chars := calculate_max_chars_per_line(buffer_window, buffer.line_count_digits);

            line := get_buffer_line(buffer, buffer_window.line);
            while line.previous {
                line = line.previous;
                lines_rendered := calculate_rendered_lines(max_chars, utf8_char_count(line));
                if lines_rendered > lines_to_offset {
                    break;
                }

                lines_to_offset -= lines_rendered;
                buffer_window.start_line--;
            }
        }
        case ScrollTo.Bottom;
            buffer_window.start_line = 0;
    }

    adjust_start_line(buffer_window);
}

resize_buffers() {
    workspace := get_workspace();
    if workspace.diff_data.displayed {
        adjust_start_line(get_active_diff_window(workspace));
        return;
    }

    if workspace.left_window.displayed
        adjust_start_line(workspace.left_window.buffer_window);
    if workspace.right_window.displayed
        adjust_start_line(workspace.right_window.buffer_window);

    debugger_window := get_debugger_window(workspace);
    if debugger_window
        adjust_start_line(debugger_window);

    run_window := get_run_window(workspace);
    if run_window
        adjust_start_line(run_window);

    terminal_window := get_terminal_window(workspace);
    if terminal_window
        adjust_start_line(terminal_window);
}

go_to_line(s32 line) {
    buffer_window, buffer := get_current_window_and_buffer();
    if buffer_window == null || buffer == null {
        return;
    }

    if !buffer.hex_view {
        record_jump(buffer_window);
    }

    if line < 0 {
        buffer_window.line = clamp(buffer.line_count + line, 0, buffer.line_count - 1);
    }
    else {
        buffer_window.line = clamp(line - 1, 0, buffer.line_count - 1);
    }

    if buffer.hex_view {
        adjust_start_byte(buffer_window, buffer);
    }
    else {
        adjust_start_line(buffer_window);
    }
}

u32 determine_max_lines() {
    buffer_window, buffer := get_current_window_and_buffer();
    if buffer_window == null {
        return global_font_config.max_lines_without_bottom_window;
    }

    max_lines, _ := determine_max_lines_and_scroll_offset(buffer_window);
    return max_lines;
}

move_line(bool up, bool with_wrap, u32 line_changes, bool move_to_first = false) {
    buffer_window, buffer := get_current_window_and_buffer();
    if buffer_window == null || buffer == null {
        return;
    }

    buffer_window.line = clamp(buffer_window.line, 0, buffer.line_count - 1);

    if buffer.hex_view {
        line := get_buffer_line(buffer, buffer_window.line);
        byte_changes := line_changes * bytes_per_line;
        move_hex_view_cursor(buffer_window, buffer, line, up, byte_changes);
        return;
    }

    workspace := get_workspace();
    if with_wrap {
        max_chars := calculate_max_chars_per_line(buffer_window, buffer.line_count_digits);
        line := get_buffer_line(buffer, buffer_window.line);

        current_column: u32 = 0;
        line_char_count := utf8_char_count(line);
        if line_char_count > 1 {
            current_column = utf8_column_at_byte(line, clamp_normal_cursor(line, buffer_window.cursor));
        }

        if !buffer_window.has_desired_column ||
           buffer_window.line != buffer_window.desired_column_line ||
           buffer_window.cursor != buffer_window.desired_column_cursor {
            buffer_window.desired_column = current_column % max_chars;
            buffer_window.has_desired_column = true;
        }

        column := buffer_window.desired_column % max_chars;

        if up {
            while line_changes > 0 {
                if line_char_count <= max_chars || current_column < max_chars {
                    if line.previous == null {
                        break;
                    }

                    line = line.previous;
                    line_char_count = utf8_char_count(line);
                    last_row_start: u32 = 0;
                    if line_char_count > 0 {
                        last_row_start = ((line_char_count - 1) / max_chars) * max_chars;
                    }
                    current_column = last_row_start + column;
                    buffer_window.line--;
                }
                else {
                    current_column -= max_chars;
                }

                line_changes--;
            }
        }
        else {
            while line_changes > 0 {
                if line_char_count <= max_chars || current_column + max_chars >= line_char_count {
                    if line.next == null {
                        break;
                    }

                    line = line.next;
                    line_char_count = utf8_char_count(line);
                    current_column = column;
                    buffer_window.line++;
                }
                else {
                    current_column += max_chars;
                }

                line_changes--;
            }
        }

        if line_char_count == 0 {
            buffer_window.cursor = 0;
        }
        else if current_column >= line_char_count {
            if edit_mode != EditMode.Normal {
                buffer_window.cursor = cast(u32, line.length);
            }
            else {
                buffer_window.cursor = utf8_prev_char(line, cast(u32, line.length));
            }
        }
        else {
            buffer_window.cursor = utf8_byte_at_column(line, current_column);
        }

        buffer_window.desired_column_line = buffer_window.line;
        buffer_window.desired_column_cursor = buffer_window.cursor;
    }
    else {
        old_line := get_buffer_line(buffer, buffer_window.line);
        if !buffer_window.has_desired_column ||
           buffer_window.line != buffer_window.desired_column_line ||
           buffer_window.cursor != buffer_window.desired_column_cursor {
            old_column: u32 = 0;
            if old_line != null && old_line.length > 0 {
                clamped_cursor := buffer_window.cursor;
                if edit_mode == EditMode.Normal {
                    clamped_cursor = clamp_normal_cursor(old_line, clamped_cursor);
                }
                else if clamped_cursor > old_line.length {
                    clamped_cursor = cast(u32, old_line.length);
                }
                old_column = utf8_column_at_byte(old_line, clamped_cursor);
            }
            buffer_window.desired_column = old_column;
            buffer_window.has_desired_column = true;
        }

        target_column := buffer_window.desired_column;

        if buffer != &workspace.agent_data.buffer || workspace.agent_data.display_thinking {
            if up {
                if line_changes > buffer_window.line {
                    buffer_window.line = 0;
                }
                else {
                    buffer_window.line -= line_changes;
                }
            }
            else {
                buffer_window.line += line_changes;
            }
        }
        else {
            line := old_line;
            if up {
                while line.previous != null && line_changes > 0 {
                    line = line.previous;
                    if line.flags != BufferLineFlags.Thinking {
                        line_changes--;
                    }
                    buffer_window.line--;
                }
            }
            else {
                while line.next != null && line_changes > 0 {
                    line = line.next;
                    if line.flags != BufferLineFlags.Thinking {
                        line_changes--;
                    }
                    buffer_window.line++;
                }
            }
        }

        buffer_window.line = clamp(buffer_window.line, 0, buffer.line_count - 1);
        new_line := get_buffer_line(buffer, buffer_window.line);
        if new_line != null && !move_to_first {
            new_char_count := utf8_char_count(new_line);
            if new_char_count == 0 {
                buffer_window.cursor = 0;
            }
            else if target_column >= new_char_count {
                if edit_mode != EditMode.Normal {
                    buffer_window.cursor = cast(u32, new_line.length);
                }
                else {
                    buffer_window.cursor = utf8_prev_char(new_line, cast(u32, new_line.length));
                }
            }
            else {
                buffer_window.cursor = utf8_byte_at_column(new_line, target_column);
            }

            buffer_window.desired_column_line = buffer_window.line;
            buffer_window.desired_column_cursor = buffer_window.cursor;
        }
    }

    buffer_window.line = clamp(buffer_window.line, 0, buffer.line_count - 1);
    adjust_start_line(buffer_window);

    if move_to_first {
        line := get_buffer_line(buffer, buffer_window.line);
        if line != null {
            cursor := 0;
            while cursor < line.length {
                char := get_char(line, cursor);
                if !is_whitespace(char) {
                    break;
                }

                cursor++;
            }

            buffer_window.cursor = cursor;
            buffer_window.has_desired_column = false;
        }
    }
}

move_cursor(bool left, u32 cursor_changes) {
    buffer_window, buffer := get_current_window_and_buffer();
    if buffer_window == null || buffer == null {
        return;
    }

    buffer_window.line = clamp(buffer_window.line, 0, buffer.line_count - 1);
    line := get_buffer_line(buffer, buffer_window.line);

    if buffer.hex_view {
        move_hex_view_cursor(buffer_window, buffer, line, left, cursor_changes);
        return;
    }

    buffer_window.has_desired_column = false;

    if line.length == 0 {
        return;
    }

    max_cursor: u32;
    if edit_mode != EditMode.Normal {
        max_cursor = cast(u32, line.length);
    }
    else {
        max_cursor = utf8_prev_char(line, cast(u32, line.length));
    }

    cursor := buffer_window.cursor;
    if cursor > max_cursor {
        cursor = max_cursor;
    }
    else if cursor < line.length {
        cursor = utf8_align_cursor(line, cursor);
    }

    if left {
        each _ in cursor_changes {
            if cursor == 0 break;
            cursor = utf8_prev_char(line, cursor);
        }
    }
    else {
        each _ in cursor_changes {
            if cursor >= max_cursor break;
            next_cursor := utf8_next_char(line, cursor);
            if next_cursor > max_cursor {
                cursor = max_cursor;
                break;
            }
            cursor = next_cursor;
        }
    }

    buffer_window.cursor = cursor;
}

move_to_start_of_word(bool forward, bool full_word) {
    buffer_window, buffer := get_current_window_and_buffer();
    if buffer_window == null || buffer == null {
        return;
    }

    line := get_buffer_line(buffer, buffer_window.line);
    if line == null {
        return;
    }

    if buffer.hex_view {
        move_hex_view_cursor(buffer_window, buffer, line, !forward, 1);
        return;
    }

    codepoint, byte_length: u32;
    is_ws := false;
    cursor: u32;
    if line.length == 0 {
        is_ws = true;
    }
    else {
        cursor = clamp_normal_cursor(line, buffer_window.cursor);
        line_char_cursor := init_line_char_cursor(line);
        codepoint, byte_length = decode_utf8(&line_char_cursor, line, cursor);
        is_ws = is_whitespace(codepoint);
    }

    if forward {
        if is_ws {
            move_to_next_non_whitespace(buffer_window, line, utf8_next_char(line, cursor));
        }
        else {
            is_text := is_text_character(codepoint);
            next_word_found, whitespace_found := false;
            line_char_cursor := init_line_char_cursor(line);
            cursor = utf8_next_char(line, cursor);
            while cursor < line.length {
                codepoint, byte_length = decode_utf8(&line_char_cursor, line, cursor);
                if is_whitespace(codepoint) {
                    whitespace_found = true;
                }
                else if whitespace_found {
                    buffer_window.cursor = cursor;
                    next_word_found = true;
                    break;
                }
                else if !full_word && (is_text != is_text_character(codepoint)) {
                    buffer_window.cursor = cursor;
                    next_word_found = true;
                    break;
                }

                cursor = utf8_next_char(line, cursor);
            }

            if !next_word_found && line.next != null {
                cursor = 0;
                line = line.next;
                buffer_window.line++;
                move_to_next_non_whitespace(buffer_window, line, cursor);
            }
        }
    }
    else {
        is_first := false;
        if !is_ws && cursor > 0 {
            is_text := is_text_character(codepoint);
            prev_offset := utf8_prev_char(line, cursor);
            line_char_cursor := init_line_char_cursor(line);
            previous_codepoint, prev_byte_length := decode_utf8(&line_char_cursor, line, prev_offset);
            if is_whitespace(previous_codepoint) {
                is_first = true;
            }
            else {
                is_first = !full_word && (is_text != is_text_character(previous_codepoint));
            }
        }

        // Go to the last non-whitespace character
        if is_ws || is_first || cursor == 0 {
            if cursor > 0 {
                cursor = utf8_prev_char(line, cursor);
            }
            else if line.previous {
                buffer_window.line--;
                line = line.previous;
                cursor = 0;
                if line.length > 0 {
                    cursor = utf8_prev_char(line, cast(u32, line.length));
                }
            }

            while true {
                char_found := false;
                if line.length > 0 {
                    line_char_cursor := init_line_char_cursor(line);
                    while true {
                        codepoint, byte_length = decode_utf8(&line_char_cursor, line, cursor);
                        if !is_whitespace(codepoint) {
                            char_found = true;
                            break;
                        }

                        if cursor == 0
                            break;

                        cursor = utf8_prev_char(line, cursor);
                    }
                }

                if char_found || line.previous == null
                    break;

                buffer_window.line--;
                line = line.previous;
                cursor = 0;
                if line.length > 0 {
                    cursor = utf8_prev_char(line, cast(u32, line.length));
                }
            }
        }

        // Move to the beginning of the word
        if line.length > 0 {
            line_char_cursor := init_line_char_cursor(line);
            is_text := is_text_character(codepoint);
            while true {
                if cursor == 0 {
                    break;
                }

                prev_offset := utf8_prev_char(line, cursor);
                previous_codepoint, prev_byte_length := decode_utf8(&line_char_cursor, line, prev_offset);
                if is_whitespace(previous_codepoint) || !full_word && (is_text != is_text_character(previous_codepoint)) {
                    break;
                }

                cursor = prev_offset;
            }
        }

        buffer_window.cursor = cursor;
    }

    adjust_start_line(buffer_window);
}

move_to_end_of_word(bool full_word) {
    buffer_window, buffer := get_current_window_and_buffer();
    if buffer_window == null || buffer == null {
        return;
    }

    line := get_buffer_line(buffer, buffer_window.line);
    if line == null {
        return;
    }

    if buffer.hex_view {
        move_hex_view_cursor(buffer_window, buffer, line, false, 1);
        return;
    }

    codepoint, byte_length: u32;
    is_ws, is_last := false;
    cursor: u32;
    last_char_offset: u32;
    if line.length == 0 {
        is_ws = true;
    }
    else {
        last_char_offset = utf8_prev_char(line, cast(u32, line.length));
        cursor = clamp_normal_cursor(line, buffer_window.cursor);
        line_char_cursor := init_line_char_cursor(line);
        codepoint, byte_length = decode_utf8(&line_char_cursor, line, cursor);
        is_ws = is_whitespace(codepoint);
    }

    if !is_ws && cursor < last_char_offset {
        is_text := is_text_character(codepoint);
        next_offset := utf8_next_char(line, cursor);
        line_char_cursor := init_line_char_cursor(line);
        next_codepoint, next_byte_length := decode_utf8(&line_char_cursor, line, next_offset);
        if is_whitespace(next_codepoint) {
            is_last = true;
        }
        else {
            is_last = !full_word && (is_text != is_text_character(next_codepoint));
        }
    }

    // Go to the next non-whitespace character
    if is_ws || is_last || cursor == last_char_offset {
        line = move_to_next_non_whitespace(buffer_window, line, utf8_next_char(line, cursor));
    }

    // Move to the end of the word
    cursor = buffer_window.cursor;
    if line.length > 0 && cursor < line.length {
        line_char_cursor := init_line_char_cursor(line);
        codepoint, byte_length = decode_utf8(&line_char_cursor, line, cursor);
        is_text := is_text_character(codepoint);
        while cursor < line.length {
            next_offset := utf8_next_char(line, cursor);
            if next_offset >= line.length {
                break;
            }

            next_codepoint, next_byte_length := decode_utf8(&line_char_cursor, line, next_offset);
            if is_whitespace(next_codepoint) || !full_word && (is_text != is_text_character(next_codepoint)) {
                break;
            }

            cursor = next_offset;
        }
    }

    buffer_window.cursor = cursor;

    adjust_start_line(buffer_window);
}

move_to_line_boundary(bool end, bool soft_boundary, bool with_wrap) {
    buffer_window, buffer := get_current_window_and_buffer();
    if buffer_window == null || buffer == null {
        return;
    }

    line := get_buffer_line(buffer, buffer_window.line);
    if line == null || buffer.hex_view {
        return;
    }

    char_count := utf8_char_count(line);
    if char_count <= 1 {
        buffer_window.cursor = 0;
        return;
    }

    if with_wrap {
        max_chars := calculate_max_chars_per_line(buffer_window, buffer.line_count_digits);
        current_column := utf8_column_at_byte(line, clamp_normal_cursor(line, buffer_window.cursor));

        if char_count > max_chars {
            column: u32 = 0;
            if end {
                while column <= current_column {
                    column += max_chars;
                }
                column--;
                column = clamp(column, 0, char_count - 1);
            }
            else {
                while column + max_chars < current_column {
                    column += max_chars;
                }
            }
            buffer_window.cursor = utf8_byte_at_column(line, column);
            return;
        }
    }

    if end {
        buffer_window.cursor = utf8_prev_char(line, cast(u32, line.length));
    }
    else {
        cursor: u32 = 0;
        if soft_boundary {
            while cursor < line.length {
                char := get_char(line, cursor);
                if !is_whitespace(char) {
                    break;
                }

                cursor++;
            }
        }
        buffer_window.cursor = cursor;
    }
}

move_block(bool forward, bool paragraph) {
    buffer_window, buffer := get_current_window_and_buffer();
    if buffer_window == null || buffer == null {
        return;
    }

    line := get_buffer_line(buffer, buffer_window.line);
    if line == null || buffer.hex_view {
        return;
    }

    record_jump(buffer_window);

    if paragraph {
        if line.length == 0 {
            if forward {
                while line.next != null && line.length == 0 {
                    buffer_window.line++;
                    line = line.next;
                }
            }
            else {
                while line.previous != null && line.length == 0 {
                    buffer_window.line--;
                    line = line.previous;
                }
            }
        }

        if forward {
            while line.next != null && line.length != 0 {
                buffer_window.line++;
                line = line.next;
            }
        }
        else {
            while line.previous != null && line.length != 0 {
                buffer_window.line--;
                line = line.previous;
            }
        }
    }
    else {
        if line.length == 0 {
            if forward {
                while line.next != null && line.length == 0 {
                    buffer_window.line++;
                    line = line.next;
                }
            }
            else {
                while line.previous != null && line.length == 0 {
                    buffer_window.line--;
                    line = line.previous;
                }

                while line.previous != null && line.previous.length != 0 {
                    buffer_window.line--;
                    line = line.previous;
                }
            }
        }
        else {
            if forward {
                while line.next != null && line.length != 0 {
                    buffer_window.line++;
                    line = line.next;
                }
            }
            else if line.previous != null && line.previous.length == 0 {
                buffer_window.line--;
                line = line.previous;
            }
            else {
                while line.previous != null && line.previous.length != 0 {
                    buffer_window.line--;
                    line = line.previous;
                }
            }
        }
    }

    buffer_window.cursor = 0;

    adjust_start_line(buffer_window);
}

move_to_syntax_match() {
    buffer_window, buffer := get_current_window_and_buffer();
    if buffer_window == null || buffer == null || buffer.hex_view {
        return;
    }

    line_number := clamp(buffer_window.line, 0, buffer.line_count - 1);
    line := get_buffer_line(buffer, line_number);

    if line.length == 0 return;

    cursor := clamp(buffer_window.cursor, 0, line.length - 1);

    match_char, complement_char: u8;
    forward, in_string, in_char, escaping := false;
    while cursor < line.length {
        complement_char = get_char(line, cursor);
        if in_string {
            if escaping {
                escaping = false;
            }
            else if complement_char == '\\' {
                escaping = true;
            }
            else if complement_char == '"' {
                in_string = false;
            }
        }
        else if in_char {
            if escaping {
                escaping = false;
            }
            else if complement_char == '\\' {
                escaping = true;
            }
            else if complement_char == '\'' {
                in_char = false;
            }
        }
        else {
            switch complement_char {
                case '"'; {
                    in_string = true;
                }
                case '\''; {
                    in_char = true;
                }
                case '('; {
                    match_char = ')';
                    forward = true;
                    break;
                }
                case ')'; {
                    match_char = '(';
                    forward = false;
                    break;
                }
                case '['; {
                    match_char = ']';
                    forward = true;
                    break;
                }
                case ']'; {
                    match_char = '[';
                    forward = false;
                    break;
                }
                case '{'; {
                    match_char = '}';
                    forward = true;
                    break;
                }
                case '}'; {
                    match_char = '{';
                    forward = false;
                    break;
                }
            }
        }

        cursor++;
    }

    if match_char == 0 return;

    found := false;
    nestings := 0;
    in_string, in_char, escaping = false;
    if forward {
        cursor++;
        while line {
            if line.length {
                each i in cursor..line.length - 1 {
                    char := get_char(line, i);
                    if in_string {
                        if escaping {
                            escaping = false;
                        }
                        else if char == '\\' {
                            escaping = true;
                        }
                        else if char == '"' {
                            in_string = false;
                        }
                    }
                    else if in_char {
                        if escaping {
                            escaping = false;
                        }
                        else if char == '\\' {
                            escaping = true;
                        }
                        else if char == '\'' {
                            in_char = false;
                        }
                    }
                    else if char == '"' {
                        in_string = true;
                    }
                    else if char == ''' {
                        in_char = true;
                    }
                    else if char == complement_char {
                        nestings++;
                    }
                    else if char == match_char {
                        if nestings > 0 {
                            nestings--;
                        }
                        else {
                            cursor = i;
                            found = true;
                            break;
                        }
                    }
                }
            }

            if found break;

            line = line.next;
            line_number++;
            cursor = 0;
        }
    }
    else {
        if cursor == 0 {
            line = line.previous;
            line_number--;

            if line {
                cursor = line.length;
            }
        }

        while line {
            if line.length {
                each i in cursor {
                    char := get_char(line, cursor - i - 1);
                    if in_string {
                        if char == '"' && (i == cursor - 1 || get_char(line, cursor - i - 2) != '\\') {
                            in_string = false;
                        }
                    }
                    else if in_char {
                        if char == '\'' && (i == cursor - 1 || get_char(line, cursor - i - 2) != '\\') {
                            in_char = false;
                        }
                    }
                    else if char == '"' {
                        in_string = true;
                    }
                    else if char == '\'' {
                        in_char = true;
                    }
                    else if char == complement_char {
                        nestings++;
                    }
                    else if char == match_char {
                        if nestings > 0 {
                            nestings--;
                        }
                        else {
                            cursor -= i + 1;
                            found = true;
                            break;
                        }
                    }
                }
            }

            if found break;

            line = line.previous;
            line_number--;

            if line {
                cursor = line.length;
            }
        }
    }

    if found {
        record_jump(buffer_window);
        buffer_window.line = line_number;
        buffer_window.cursor = cursor;
        adjust_start_line(buffer_window);
    }
}

find_character_in_line(bool forward, bool before, string char) {
    if char.length == 0 return;

    buffer_window, buffer := get_current_window_and_buffer();
    if buffer_window == null || buffer == null || buffer.hex_view {
        return;
    }

    line := get_buffer_line(buffer, buffer_window.line);
    if line == null || line.length == 0 {
        return;
    }

    target_codepoint, target_byte_length := decode_utf8(char, 0);
    cursor := clamp_normal_cursor(line, buffer_window.cursor);
    line_char_cursor := init_line_char_cursor(line);
    char_found := false;

    if forward {
        cursor = utf8_next_char(line, cursor);
        while cursor < line.length {
            codepoint, byte_length := decode_utf8(&line_char_cursor, line, cursor);
            if codepoint == target_codepoint {
                char_found = true;
                break;
            }

            cursor = utf8_next_char(line, cursor);
        }

        if char_found && before {
            cursor = utf8_prev_char(line, cursor);
        }
    }
    else if cursor > 0 {
        cursor = utf8_prev_char(line, cursor);
        while true {
            codepoint, byte_length := decode_utf8(&line_char_cursor, line, cursor);
            if codepoint == target_codepoint {
                char_found = true;
                break;
            }

            if cursor == 0
                break;

            cursor = utf8_prev_char(line, cursor);
        }

        if char_found && before {
            cursor = utf8_next_char(line, cursor);
        }
    }

    if char_found {
        buffer_window.cursor = cursor;
    }
}

find_value_in_buffer(string value, bool next) {
    if value.length == 0 return;

    buffer_window, buffer := get_current_window_and_buffer();
    if buffer_window == null || buffer == null {
        return;
    }

    start_line := clamp(buffer_window.line, 0, buffer.line_count - 1);
    line := get_buffer_line(buffer, start_line);

    start_cursor := 0;
    if line.length
        start_cursor = clamp(buffer_window.cursor, 0, line.length - 1);

    cursor := start_cursor;
    line_number := start_line;
    found, wrapped := false;

    if next {
        cursor++;
        while true {
            // Only check if there are enough characters in the line to match the string
            if line.child == null && cursor + value.length <= line.length {
                search_length: u64 = cast(u64, line.length - cursor);
                if wrapped && line_number == start_line {
                    max_end := cast(u64, start_cursor + value.length);
                    if max_end < cast(u64, line.length) {
                        if max_end <= cast(u64, cursor) {
                            search_length = 0;
                        }
                        else {
                            search_length = max_end - cast(u64, cursor);
                        }
                    }
                }

                if search_length >= cast(u64, value.length) {
                    found_offset := simd_find_substring(line.data.data + cursor, search_length, value.data, cast(u64, value.length));
                    if found_offset >= 0 {
                        cursor += cast(u32, found_offset);
                        found = true;
                    }
                }
            }
            else {
                while cursor + value.length <= line.length {
                    if get_char(line, cursor) == value[0] {
                        matched := true;
                        each i in 1..value.length - 1 {
                            if get_char(line, cursor + i) != value[i] {
                                matched = false;
                                break;
                            }
                        }

                        if matched {
                            found = true;
                            break;
                        }
                    }

                    if wrapped && line_number == start_line && cursor == start_cursor {
                        break;
                    }

                    cursor++;
                }
            }

            if found || (wrapped && line_number == start_line) {
                break;
            }

            if line.next {
                line = line.next;
                cursor = 0;
                line_number++;
            }
            else {
                wrapped = true;
                line = buffer.lines;
                cursor = 0;
                line_number = 0;
            }
        }
    }
    else {
        cursor--;
        while true {
            // Only check if there are enough characters in the line to match the string
            if line.child == null && line.length >= value.length && cursor >= value.length - 1 {
                min_cursor: u32 = value.length - 1;
                if wrapped && line_number == start_line && start_cursor > min_cursor {
                    min_cursor = start_cursor;
                }

                last_char := value[value.length - 1];
                search_end: u64 = cast(u64, cursor) + 1;
                while search_end > cast(u64, min_cursor) {
                    found_offset := simd_find_byte_reverse(line.data.data + min_cursor, search_end - cast(u64, min_cursor), last_char);
                    if found_offset < 0 break;

                    candidate_end := min_cursor + cast(u32, found_offset);
                    candidate_start := candidate_end - (value.length - 1);
                    matched := true;
                    each i in value.length - 1 {
                        if line.data[candidate_start + i] != value[i] {
                            matched = false;
                            break;
                        }
                    }

                    if matched {
                        cursor = candidate_start;
                        found = true;
                        break;
                    }

                    search_end = cast(u64, candidate_end);
                }
            }
            else {
                while line.length >= value.length && cursor >= value.length - 1 {
                    if get_char(line, cursor) == value[value.length - 1] {
                        matched := true;
                        each i in 1..value.length - 1 {
                            if get_char(line, cursor - i) != value[value.length - 1 - i] {
                                matched = false;
                                break;
                            }
                        }

                        if matched {
                            cursor -= value.length - 1;
                            found = true;
                            break;
                        }
                    }

                    if wrapped && line_number == start_line && cursor == start_cursor {
                        break;
                    }

                    cursor--;
                }
            }

            if found || (wrapped && line_number == start_line) {
                break;
            }

            if line.previous {
                line = line.previous;

                cursor = 0;
                if line.length {
                    cursor = line.length - 1;
                }
                line_number--;
            }
            else {
                wrapped = true;
                while line.next {
                    line = line.next;
                }

                cursor = 0;
                if line.length {
                    cursor = line.length - 1;
                }
                line_number = buffer.line_count - 1;
            }
        }
    }

    if found {
        record_jump(buffer_window);
        buffer_window.line = line_number;
        buffer_window.cursor = cursor;
        adjust_start_line(buffer_window);
    }
}

struct FindAndReplaceData {
    buffer_window: BufferWindow*;
    buffer: Buffer*;
    value: string;
    new_value: string;
    start_line: u32;
    start_cursor: u32;
    end_line: u32;
    end_cursor: u32;
    block: bool;
    line: BufferLine*;
    line_number: u32;
    cursor: u32;
    index: u32;
    end_index: u32;
}

find_and_replace_data: FindAndReplaceData;

bool begin_replace_value_in_buffer(string value, string new_value) {
    if value.length == 0 return false;

    find_and_replace_data.buffer_window, find_and_replace_data.buffer = get_current_window_and_buffer();
    if find_and_replace_data.buffer_window == null || find_and_replace_data.buffer == null || find_and_replace_data.buffer.read_only || find_and_replace_data.buffer.hex_view {
        return false;
    }

    find_and_replace_data.value = value;
    find_and_replace_data.new_value = new_value;
    find_and_replace_data.block = false;

    switch edit_mode {
        case EditMode.Visual; {
            if find_and_replace_data.buffer_window.line == visual_mode_data.line {
                find_and_replace_data.start_line = find_and_replace_data.buffer_window.line;
                find_and_replace_data.end_line = find_and_replace_data.buffer_window.line;
                if find_and_replace_data.buffer_window.cursor < visual_mode_data.cursor {
                    find_and_replace_data.start_cursor = find_and_replace_data.buffer_window.cursor;
                    find_and_replace_data.end_cursor = visual_mode_data.cursor;
                }
                else {
                    find_and_replace_data.start_cursor = visual_mode_data.cursor;
                    find_and_replace_data.end_cursor = find_and_replace_data.buffer_window.cursor;
                }
            }
            else if find_and_replace_data.buffer_window.line < visual_mode_data.line {
                find_and_replace_data.start_line = find_and_replace_data.buffer_window.line;
                find_and_replace_data.start_cursor = find_and_replace_data.buffer_window.cursor;
                find_and_replace_data.end_line = visual_mode_data.line;
                find_and_replace_data.end_cursor = visual_mode_data.cursor;
            }
            else {
                find_and_replace_data.start_line = visual_mode_data.line;
                find_and_replace_data.start_cursor = visual_mode_data.cursor;
                find_and_replace_data.end_line = find_and_replace_data.buffer_window.line;
                find_and_replace_data.end_cursor = find_and_replace_data.buffer_window.cursor;
            }
        }
        case EditMode.VisualLine; {
            find_and_replace_data.start_line, find_and_replace_data.end_line = get_visual_start_and_end_lines(find_and_replace_data.buffer_window);
            find_and_replace_data.start_cursor = 0;
            find_and_replace_data.end_cursor = 0xFFFFFFF;
        }
        case EditMode.VisualBlock; {
            find_and_replace_data.start_line, find_and_replace_data.end_line = get_visual_start_and_end_lines(find_and_replace_data.buffer_window);
            find_and_replace_data.start_cursor, find_and_replace_data.end_cursor = get_visual_start_and_end_cursors(find_and_replace_data.buffer_window);
            find_and_replace_data.block = true;
        }
        default; {
            find_and_replace_data.start_line = find_and_replace_data.buffer.write_start_line;
            find_and_replace_data.start_cursor = 0;
            find_and_replace_data.end_line = find_and_replace_data.buffer.line_count - 1;
            find_and_replace_data.end_cursor = 0xFFFFFFF;
        }
    }

    if find_and_replace_data.start_line < find_and_replace_data.buffer.write_start_line {
        return false;
    }

    find_and_replace_data.line_number = find_and_replace_data.start_line;
    find_and_replace_data.cursor = find_and_replace_data.start_cursor;
    find_and_replace_data.index = find_and_replace_data.start_cursor;
    find_and_replace_data.line = get_buffer_line(find_and_replace_data.buffer, find_and_replace_data.line_number);
    set_end_index();

    return true;
}

bool find_next_value_in_buffer(bool move_cursor = true) {
    value_lines := split_string(find_and_replace_data.value);

    while find_and_replace_data.line != null && find_and_replace_data.line_number + value_lines.length - 1 <= find_and_replace_data.end_line {
        // Only check if there are enough characters in the line to match the string
        while find_and_replace_data.index + value_lines[0].length <= find_and_replace_data.end_index {
            if get_char(find_and_replace_data.line, find_and_replace_data.cursor) == find_and_replace_data.value[0] {
                matched := true;
                if value_lines.length == 1 {
                    each i in 1..find_and_replace_data.value.length - 1 {
                        if get_char(find_and_replace_data.line, find_and_replace_data.cursor + i) != find_and_replace_data.value[i] {
                            matched = false;
                            break;
                        }
                    }
                }
                else {
                    current_line := find_and_replace_data.line;
                    cursor := find_and_replace_data.cursor;
                    each line, i in value_lines {
                        if i < value_lines.length - 1 {
                            if current_line.length - cursor == line.length {
                                each j in line.length {
                                    if get_char(current_line, cursor + j) != line[j] {
                                        matched = false;
                                        break;
                                    }
                                }

                                if !matched {
                                    break;
                                }
                            }
                            else {
                                matched = false;
                                break;
                            }

                            current_line = current_line.next;
                            cursor = 0;
                        }
                        else {
                            each j in line.length {
                                if get_char(current_line, cursor + j) != line[j] {
                                    matched = false;
                                    break;
                                }
                            }
                        }
                    }
                }

                if matched {
                    if move_cursor {
                        find_and_replace_data.buffer_window.line = find_and_replace_data.line_number;
                        find_and_replace_data.buffer_window.cursor = find_and_replace_data.cursor;
                        adjust_start_line(find_and_replace_data.buffer_window);
                    }
                    return true;
                }
            }

            find_and_replace_data.cursor++;
            find_and_replace_data.index++;
        }

        find_and_replace_data.line = find_and_replace_data.line.next;
        find_and_replace_data.cursor = 0;
        find_and_replace_data.index = 0;
        find_and_replace_data.line_number++;

        if find_and_replace_data.block {
            find_and_replace_data.cursor = find_and_replace_data.start_cursor;
        }

        set_end_index();
    }

    return false;
}

set_end_index() {
    if find_and_replace_data.line {
        find_and_replace_data.end_index = find_and_replace_data.line.length;
        if (find_and_replace_data.block || find_and_replace_data.line_number == find_and_replace_data.end_line) && find_and_replace_data.end_cursor < find_and_replace_data.line.length {
            find_and_replace_data.end_index = find_and_replace_data.end_cursor + 1;
        }
    }
}

replace_value_in_buffer() {
    // Delete the current text
    lines := 1;
    each i in find_and_replace_data.value.length {
        if find_and_replace_data.value[i] == '\n' {
            lines++;
        }
    }

    line_number := find_and_replace_data.line_number;

    begin_change(find_and_replace_data.buffer, line_number, line_number + lines - 1, find_and_replace_data.cursor, line_number);

    if lines == 1 {
        delete_from_line(find_and_replace_data.line, find_and_replace_data.cursor, find_and_replace_data.cursor + find_and_replace_data.value.length, false);
        find_and_replace_data.index += find_and_replace_data.value.length;
    }
    else {
        last_delete_length := 0;
        line_to_merge := find_and_replace_data.line;
        each i in find_and_replace_data.value.length {
            if find_and_replace_data.value[i] == '\n' {
                last_delete_length = 0;
                line_to_merge = line_to_merge.next;
            }
            else {
                last_delete_length++;
            }
        }

        line_to_merge_length := line_to_merge.length;

        merge_lines(find_and_replace_data.buffer, find_and_replace_data.line, line_to_merge, find_and_replace_data.cursor, last_delete_length, false);

        find_and_replace_data.end_line -= lines - 1;

        find_and_replace_data.index = last_delete_length;
        find_and_replace_data.end_index = line_to_merge_length;
        if find_and_replace_data.line_number == find_and_replace_data.end_line && find_and_replace_data.end_cursor < line_to_merge_length {
            find_and_replace_data.end_index = find_and_replace_data.end_cursor + 1;
        }
    }

    // Replace with the new text
    new_lines := 1;
    each i in find_and_replace_data.new_value.length {
        if find_and_replace_data.new_value[i] == '\n' {
            new_lines++;
        }
    }

    if new_lines == 1 {
        add_text_to_line(find_and_replace_data.buffer_window, find_and_replace_data.line, find_and_replace_data.new_value, find_and_replace_data.cursor);
        find_and_replace_data.cursor += find_and_replace_data.new_value.length;
    }
    else {
        new_value_lines: Array<string>[new_lines];
        index := 0;
        str: string = { data = find_and_replace_data.new_value.data; }
        each i in find_and_replace_data.new_value.length {
            if find_and_replace_data.new_value[i] == '\n' {
                new_value_lines[index++] = str;
                str = { length = 0; data = find_and_replace_data.new_value.data + i + 1; }
            }
            else {
                str.length++;
            }
        }
        new_value_lines[index++] = str;

        each line_text, i in new_value_lines {
            if line_text.length {
                add_text_to_line(find_and_replace_data.buffer_window, find_and_replace_data.line, line_text, find_and_replace_data.cursor);
                find_and_replace_data.cursor += line_text.length;
            }

            if i < new_lines - 1 {
                find_and_replace_data.line = add_new_line(find_and_replace_data.buffer_window, find_and_replace_data.buffer, find_and_replace_data.line, find_and_replace_data.cursor);
                find_and_replace_data.cursor = 0;
            }
        }

        find_and_replace_data.end_line += new_lines - 1;
        find_and_replace_data.line_number += new_lines - 1;
    }

    record_change(find_and_replace_data.buffer, line_number, line_number + new_lines - 1, find_and_replace_data.cursor, find_and_replace_data.line_number);
}

// Formatting specific functions
change_selected_line_commenting() {
    buffer_window, buffer := get_current_window_and_buffer();
    if buffer_window == null || buffer == null || buffer.read_only || buffer.hex_view || buffer.syntax == null || string_is_empty(buffer.syntax.single_line_comment) {
        return;
    }

    start_line, end_line: u32;
    switch edit_mode {
        case EditMode.Normal; {
            start_line = buffer_window.line;
            end_line = buffer_window.line;
        }
        case EditMode.Visual;
        case EditMode.VisualLine;
        case EditMode.VisualBlock; {
            start_line, end_line = get_visual_start_and_end_lines(buffer_window);
        }
    }

    if start_line < buffer.write_start_line return;

    begin_change(buffer, start_line, end_line, buffer_window.cursor, buffer_window.line);

    starting_line := get_buffer_line(buffer, start_line);
    comment_string := buffer.syntax.single_line_comment;

    // Determine whether to comment or uncomment the lines
    all_lines_commented := true;
    comment_cursor: u32 = 0xFFFFFFF;
    {
        line := starting_line;
        line_number := start_line;
        while line != null && line_number <= end_line {
            if line.length > 0 && line.length < comment_string.length {
                all_lines_commented = false;
                comment_cursor = 0;
            }
            else {
                each i in line.length {
                    if get_char(line, i) != ' ' {
                        has_comment := false;
                        if comment_string.length <= line.length - i {
                            has_comment = true;
                            each j in comment_string.length {
                                if get_char(line, i + j) != comment_string[j] {
                                    has_comment = false;
                                    break;
                                }
                            }
                        }

                        if i < comment_cursor {
                            comment_cursor = i;
                        }

                        if !has_comment {
                            all_lines_commented = false;
                        }

                        break;
                    }
                }
            }

            line = line.next;
            line_number++;
        }
    }

    if all_lines_commented {
        line := starting_line;
        line_number := start_line;
        while line != null && line_number <= end_line {
            each i in line.length {
                if get_char(line, i) != ' ' {
                    delete_length := comment_string.length;
                    if i + delete_length < line.length && get_char(line, i + delete_length) == ' ' {
                        delete_length++;
                    }

                    delete_from_line(line, i, i + delete_length, false);
                    break;
                }
            }

            line = line.next;
            line_number++;
        }
    }
    else {
        line := starting_line;
        line_number := start_line;
        while line != null && line_number <= end_line {
            if comment_cursor < line.length {
                add_text_to_line(buffer_window, line, comment_string, comment_cursor);
                add_text_to_line(buffer_window, line, " ", comment_cursor + comment_string.length);
            }

            line = line.next;
            line_number++;
        }
    }

    record_change(buffer, start_line, end_line, buffer_window.cursor, buffer_window.line);

    edit_mode = EditMode.Normal;
}

toggle_casing(bool upper) {
    buffer_window, buffer := get_current_window_and_buffer();
    if buffer_window == null || buffer == null || buffer.read_only || buffer.hex_view {
        return;
    }

    start_line, end_line, start_cursor, end_cursor, block_start_column, block_end_column: u32;
    block := false;
    switch edit_mode {
        case EditMode.Normal; {
            start_line = buffer_window.line;
            end_line = buffer_window.line;
            start_cursor = buffer_window.cursor;
            end_cursor = buffer_window.cursor;
        }
        case EditMode.Visual; {
            if buffer_window.line == visual_mode_data.line {
                start_line = buffer_window.line;
                end_line = buffer_window.line;
                if buffer_window.cursor > visual_mode_data.cursor {
                    start_cursor = visual_mode_data.cursor;
                    end_cursor = buffer_window.cursor;
                }
                else {
                    start_cursor = buffer_window.cursor;
                    end_cursor = visual_mode_data.cursor;
                }
            }
            else if buffer_window.line > visual_mode_data.line {
                start_line = visual_mode_data.line;
                end_line = buffer_window.line;
                start_cursor = visual_mode_data.cursor;
                end_cursor = buffer_window.cursor;
            }
            else {
                start_line = buffer_window.line;
                end_line = visual_mode_data.line;
                start_cursor = buffer_window.cursor;
                end_cursor = visual_mode_data.cursor;
            }
        }
        case EditMode.VisualLine; {
            start_line, end_line = get_visual_start_and_end_lines(buffer_window);
            start_cursor = 0;
            end_cursor = 0xFFFFFFF;
        }
        case EditMode.VisualBlock; {
            start_line, end_line = get_visual_start_and_end_lines(buffer_window);
            block_start_column, block_end_column = get_visual_block_columns(buffer, buffer_window);
            block = true;
        }
    }

    if start_line < buffer.write_start_line return;

    line_number := start_line;
    cursor := start_cursor;
    line := get_buffer_line(buffer, line_number);
    while line != null && line_number <= end_line {
        line_end_cursor := end_cursor;
        if block {
            if block_start_column >= utf8_char_count(line) {
                line = line.next;
                line_number++;
                continue;
            }
            cursor = utf8_byte_at_column(line, block_start_column);
            line_end_cursor = utf8_byte_at_column(line, block_end_column);
        }
        else if cursor < line.length {
            cursor = utf8_align_cursor(line, cursor);
        }

        while cursor < line.length && ((!block && line_number != end_line) || cursor <= line_end_cursor) {
            char := get_char(line, cursor);
            if char < 128 {
                if upper {
                    if char >= 'a' && char <= 'z' {
                        set_char(line, cursor, char - 0x20);
                    }
                }
                else if char >= 'A' && char <= 'Z' {
                    set_char(line, cursor, char + 0x20);
                }
            }

            cursor = utf8_next_char(line, cursor);
        }

        line = line.next;
        line_number++;
        cursor = 0;
    }
}

align_enum_values(BufferWindow* buffer_window, Buffer* buffer, u32 start_line, u32 end_line) {
    line_count := end_line - start_line + 1;
    matches := temp_allocate_array<EnumLineMatch>(line_count);

    starting_line := get_buffer_line(buffer, start_line);
    matched_count: u32 = 0;
    maximum_name_end_column: u32 = 0;
    {
        line := starting_line;
        each line_index in line_count {
            if line == null break;

            match := parse_enum_line(line);
            matches[line_index] = match;
            if match.matched {
                matched_count++;
                if match.name_end_column > maximum_name_end_column {
                    maximum_name_end_column = match.name_end_column;
                }
            }

            line = line.next;
        }
    }

    if matched_count == 0 return;

    target_equals_column := maximum_name_end_column + 1;

    has_modifications := false;
    {
        line := starting_line;
        each line_index in line_count {
            if line == null break;

            match := matches[line_index];
            if match.matched {
                spaces_before_equals := target_equals_column - match.name_end_column;
                if !is_enum_line_aligned(line, match, spaces_before_equals) {
                    has_modifications = true;
                    break;
                }
            }

            line = line.next;
        }
    }

    if !has_modifications return;

    begin_change(buffer, start_line, end_line, buffer_window.cursor, buffer_window.line);

    {
        line := starting_line;
        each line_index in line_count {
            if line == null break;

            match := matches[line_index];
            if match.matched {
                spaces_before_equals := target_equals_column - match.name_end_column;
                if !is_enum_line_aligned(line, match, spaces_before_equals) {
                    value_length := line.length - match.value_start_byte;
                    new_length := match.name_end_byte + spaces_before_equals + 2 + value_length;
                    new_line_buffer := temp_allocate_array<u8>(new_length);

                    write_index: u32 = 0;
                    write_index = copy_line_into_buffer(new_line_buffer.data, line, write_index, 0, cast(s32, match.name_end_byte) - 1);

                    each _ in spaces_before_equals {
                        new_line_buffer[write_index++] = ' ';
                    }

                    new_line_buffer[write_index++] = '=';
                    new_line_buffer[write_index++] = ' ';

                    write_index = copy_line_into_buffer(new_line_buffer.data, line, write_index, match.value_start_byte, cast(s32, line.length) - 1);

                    new_line_text: string = { length = write_index; data = new_line_buffer.data; }
                    add_text_to_line(buffer_window, line, new_line_text, clear = true);
                }
            }

            line = line.next;
        }
    }

    current_line := get_buffer_line(buffer, buffer_window.line);
    buffer_window.cursor = clamp_normal_cursor(current_line, buffer_window.cursor);

    record_change(buffer, start_line, end_line, buffer_window.cursor, buffer_window.line);
}


// Data structures
struct BufferLock {
    state: u32;
}

WRITER_ACTIVE:       u32 = 0x80000000; #const
WRITER_WAITING_MASK: u32 = 0x7FFF0000; #const
WRITER_WAITING_ONE:  u32 = 0x00010000; #const
READER_MASK:         u32 = 0x0000FFFF; #const

lock_buffer_read(Buffer* buffer) {
    if buffer == null return;

    lock := &buffer.lock;
    spins: u32 = 0;
    while true {
        state := lock.state;
        if (state & (WRITER_ACTIVE | WRITER_WAITING_MASK)) == 0 {
            if compare_exchange(&lock.state, state + 1, state) == state {
                return;
            }
        }
        else {
            spin_backoff(&spins);
        }
    }
}

unlock_buffer_read(Buffer* buffer) {
    if buffer == null return;
    atomic_decrement(&buffer.lock.state);
}

lock_buffer_write(Buffer* buffer) {
    if buffer == null return;

    lock := &buffer.lock;
    if compare_exchange(&lock.state, WRITER_ACTIVE, 0) == 0 {
        return;
    }

    atomic_add(&lock.state, WRITER_WAITING_ONE);
    spins: u32 = 0;
    while true {
        state := lock.state;
        if (state & (WRITER_ACTIVE | READER_MASK)) == 0 {
            next := (state - WRITER_WAITING_ONE) | WRITER_ACTIVE;
            if compare_exchange(&lock.state, next, state) == state {
                return;
            }
        }
        else {
            spin_backoff(&spins);
        }
    }
}

unlock_buffer_write(Buffer* buffer) {
    if buffer == null return;

    lock := &buffer.lock;
    while true {
        state := lock.state;
        if compare_exchange(&lock.state, state & !WRITER_ACTIVE, state) == state {
            return;
        }
    }
}

init_scratch_buffer(Buffer* buffer) {
    line := allocate_line();
    initial: Buffer = {
        is_scratch = true;
        title = get_scratch_buffer_title;
        line_count = 1;
        line_count_digits = 1;
        lines = line;
        last_line = line;
    }
    *buffer = initial;
}

struct Buffer {
    next: Buffer*;
    path_hash: u64;
    lock: BufferLock;
    closed: bool;
    read_only: bool;
    is_scratch: bool;
    write_start_line: u32;
    has_changes: bool;
    path_allocated: bool;
    hex_view: bool;
    is_binary: bool;
    relative_path: string;
    title: GetBufferTitle;
    line_count: u32;
    line_count_digits: u32;
    lines: BufferLine*;
    last_line: BufferLine*;
    structure_generation: u64;
    syntax_valid_line_count: u32;
    syntax_valid_line: BufferLine*;
    last_change: Change*;
    next_change: Change*;
    syntax: Syntax*;
    escape_codes: EscapeCode*;
    last_escape_code: EscapeCode*;
    escape_code_parse_state: EscapeCodeParseState;
    breakpoints: Breakpoint*;
    on_save: OnSave;
}

interface string GetBufferTitle()
interface OnSave()

free_buffer(Buffer* buffer, bool free_pointer = true, bool free_path = false) {
    if buffer == null return;

    free_lines(buffer.lines);
    clear_buffer_changes(buffer);

    free_escape_codes(buffer.escape_codes);
    buffer.escape_codes = null;
    buffer.last_escape_code = null;

    free_breakpoints(buffer.breakpoints);
    buffer.breakpoints = null;

    if free_path && buffer.path_allocated {
        buffer.relative_path.length = 0;
        free_allocation(buffer.relative_path.data);
    }

    if free_pointer {
        free_allocation(buffer);
    }
}

free_escape_codes(EscapeCode* escape_code) {
    while escape_code {
        next := escape_code.next;
        free_allocation(escape_code);
        escape_code = next;
    }
}

clear_buffer_and_window(Buffer* buffer, BufferWindow* buffer_window) {
    buffer_window.cursor = 0;
    buffer_window.line = 0;
    buffer_window.start_line = 0;

    if buffer.line_count == 0 {
        buffer.line_count = 1;
        buffer.line_count_digits = 1;
        buffer.lines = allocate_line();
        buffer.last_line = buffer.lines;
    }
    else if buffer.line_count == 1 {
        free_child_lines(buffer.lines.child);
        buffer.lines.length = 0;
        buffer.lines.flags = BufferLineFlags.None;
        buffer.lines.child = null;
        buffer.last_line = buffer.lines;
    }
    else {
        line := buffer.lines;

        buffer.line_count = 1;
        buffer.line_count_digits = 1;
        buffer.lines = allocate_line();
        buffer.last_line = buffer.lines;

        while line {
            next := line.next;
            free_line_and_children(line);
            line = next;
        }
    }

    escape_code := buffer.escape_codes;
    while escape_code {
        next := escape_code.next;
        free_allocation(escape_code);
        escape_code = next;
    }

    buffer.escape_codes = null;
    buffer.last_escape_code = null;
    mark_buffer_changed(buffer);
}

line_buffer_length := 500; #const

struct BufferLine {
    allocated: bool;
    arena_index: u8;
    index: u16;
    flags: BufferLineFlags;
    length: u64;
    data: string;
    previous: BufferLine*;
    next: BufferLine*;
    parent: BufferLine*;
    child: BufferLine*;
}

[flags]
enum BufferLineFlags : u16 {
    None             = 0x0;
    Thinking         = 0x1;
    Message          = 0x2;
    SyntaxEndComment = 0x4;
    SyntaxEndString  = 0x8;
}

struct EscapeCode {
    line: u32;
    column: u32;
    reset: bool;
    foreground_color: Vector4;
    background_color: Vector4;
    next: EscapeCode*;
}

struct EscapeCodeParseState {
    parsing: bool;
    needs_open_bracket: bool;
    reset: bool;
    current_code: u32;
    foreground_color: Vector4;
    background_color: Vector4;
}

open_buffers_list() {
    change_buffer_filter(empty_string);
    start_list_mode("Buffers", get_open_buffers, get_open_buffer_count, get_buffer, change_buffer_filter, null, open_buffer);
}

search_for_value_in_buffer() {
    buffer_window, buffer := get_current_window_and_buffer();
    if buffer_window == null || buffer == null {
        return;
    }

    line := get_buffer_line(buffer, buffer_window.line);
    if line == null || line.length == 0 {
        return;
    }

    cursor := clamp_normal_cursor(line, buffer_window.cursor);
    line_char_cursor := init_line_char_cursor(line);
    cursor_codepoint, cursor_byte_length := decode_utf8(&line_char_cursor, line, cursor);
    if cursor_codepoint == ' ' {
        return;
    }

    start_index := cursor;
    while start_index > 0 {
        prev_index := utf8_prev_char(line, start_index);
        prev_codepoint, prev_byte_length := decode_utf8(&line_char_cursor, line, prev_index);
        if !is_text_character(prev_codepoint) {
            break;
        }

        start_index = prev_index;
    }

    end_index := utf8_next_char(line, cursor);
    while end_index < line.length {
        next_codepoint, next_byte_length := decode_utf8(&line_char_cursor, line, end_index);
        if !is_text_character(next_codepoint) {
            break;
        }

        end_index = utf8_next_char(line, end_index);
    }

    length := end_index - start_index;
    search_buffer: Array<u8>[length];
    search: string = { length = length; data = search_buffer.data; }

    index := 0;
    each i in start_index..end_index - 1 {
        search[index++] = get_char(line, i);
    }

    open_search_list(search);
}

// Buffer and window functions
struct BufferWindow {
    cursor: u32;
    line: u32;
    start_line: u32;
    start_byte: u32;
    desired_column: u32;
    desired_column_line: u32;
    desired_column_cursor: u32;
    has_desired_column: bool;
    buffer: Buffer*;
    is_static_window: bool;
    previous: BufferWindow*;
    next: BufferWindow*;
    cached_start_line_index: u32;
    cached_start_line: BufferLine*;
    cached_buffer_lines: BufferLine*;
    cached_buffer_generation: u64;
}

struct EditorWindow {
    displayed: bool;
    buffer_window: BufferWindow*;
    current_jump: Jump*;
}

enum SelectedWindow {
    Left;
    Right;
}

BufferWindow* get_current_window() {
    workspace := get_workspace();
    if workspace.diff_data.displayed {
        return get_active_diff_window(workspace);
    }

    editor_window: EditorWindow*;
    switch workspace.current_window {
        case SelectedWindow.Left;
            editor_window = &workspace.left_window;
        case SelectedWindow.Right;
            editor_window = &workspace.right_window;
    }

    bottom_window, bottom_focused := get_bottom_window(workspace);
    if bottom_focused && bottom_window != null {
        return bottom_window;
    }

    return editor_window.buffer_window;
}

BufferWindow*, bool, bool, bool get_bottom_window(Workspace* workspace) {
    debugger_window := get_debugger_window(workspace);
    if debugger_window {
        return debugger_window, workspace.bottom_window_selected, !workspace.debugger_data.views_focused, false;
    }

    run_window := get_run_window(workspace);
    if run_window {
        return run_window, workspace.bottom_window_selected, true, true;
    }

    terminal_window := get_terminal_window(workspace);
    if terminal_window {
        return terminal_window, workspace.bottom_window_selected, true, true;
    }

    return null, false, false, false;
}

BufferWindow*, Buffer* get_current_window_and_buffer() {
    buffer_window := get_current_window();
    buffer := get_buffer_from_window(buffer_window);
    return buffer_window, buffer;
}

Buffer* get_buffer_from_window(BufferWindow* buffer_window) {
    if buffer_window {
        return buffer_window.buffer;
    }

    return null;
}

invalidate_syntax_cache(Buffer* buffer, u32 from_line = 0) {
    if buffer == null return;

    if from_line == 0 || buffer.syntax_valid_line == null {
        buffer.syntax_valid_line_count = 0;
        buffer.syntax_valid_line = null;
        return;
    }

    if from_line < buffer.syntax_valid_line_count {
        steps_back := buffer.syntax_valid_line_count - from_line;
        if steps_back <= from_line {
            line := buffer.syntax_valid_line;
            each i in steps_back {
                if line == null break;
                line = line.previous;
            }
            if line {
                buffer.syntax_valid_line = line;
                buffer.syntax_valid_line_count = from_line;
            }
            else {
                buffer.syntax_valid_line = null;
                buffer.syntax_valid_line_count = 0;
            }
        }
        else {
            buffer.syntax_valid_line_count = 0;
            buffer.syntax_valid_line = null;
        }
    }
}

mark_buffer_changed(Buffer* buffer, u32 from_line = 0) {
    if buffer == null return;
    buffer.structure_generation++;
    invalidate_syntax_cache(buffer, from_line);
}

BufferLine* get_window_start_line(BufferWindow* window, Buffer* buffer, u32 start_line) {
    if window.cached_start_line != null &&
        window.cached_buffer_lines == buffer.lines &&
        window.cached_buffer_generation == buffer.structure_generation {
        line := window.cached_start_line;
        if start_line > window.cached_start_line_index {
            delta := start_line - window.cached_start_line_index;
            each i in delta {
                if line == null break;
                line = line.next;
            }
        }
        else if start_line < window.cached_start_line_index {
            delta := window.cached_start_line_index - start_line;
            each i in delta {
                if line == null break;
                line = line.previous;
            }
        }

        if line != null {
            window.cached_start_line_index = start_line;
            window.cached_start_line = line;
            return line;
        }
    }

    line := get_buffer_line(buffer, start_line);
    window.cached_start_line_index = start_line;
    window.cached_start_line = line;
    window.cached_buffer_lines = buffer.lines;
    window.cached_buffer_generation = buffer.structure_generation;
    return line;
}

BufferLine* get_buffer_line(Buffer* buffer, u32 target_line) {
    if buffer.line_count == 0 return buffer.lines;
    target_line = clamp(target_line, 0, buffer.line_count - 1);

    if buffer.last_line != null && buffer.last_line.next == null {
        if target_line == buffer.line_count - 1 {
            return buffer.last_line;
        }

        if target_line > buffer.line_count / 2 {
            line_number := buffer.line_count - 1;
            line := buffer.last_line;
            while line != null && line_number > target_line {
                line_number--;
                line = line.previous;
            }
            if line != null return line;
        }
    }

    line_number: u32;
    line := buffer.lines;

    while line != null {
        if line_number == target_line {
            break;
        }

        line_number++;
        line = line.next;
    }

    if line != null && line.next == null {
        buffer.last_line = line;
    }

    return line;
}

struct LineCharCursor {
    chunk: BufferLine*;
    chunk_start: u64;
    chunk_length: u64;
}

LineCharCursor init_line_char_cursor(BufferLine* line) #inline {
    cursor: LineCharCursor = {
        chunk = line;
        chunk_start = 0;
        chunk_length = clamp(line.length, 0, line_buffer_length);
    }
    return cursor;
}

u8 get_char_at(LineCharCursor* cursor, BufferLine* line, u64 index) #inline {
    if index >= line.length return 0;

    if index >= cursor.chunk_start && index < cursor.chunk_start + cursor.chunk_length {
        return cursor.chunk.data[index - cursor.chunk_start];
    }

    if index < cursor.chunk_start {
        cursor.chunk = line;
        cursor.chunk_start = 0;
        cursor.chunk_length = clamp(line.length, 0, line_buffer_length);
    }

    while index >= cursor.chunk_start + cursor.chunk_length {
        cursor.chunk_start += cursor.chunk_length;
        if cursor.chunk == line {
            cursor.chunk = line.child;
        }
        else {
            cursor.chunk = cursor.chunk.next;
        }
        if cursor.chunk == null return 0;
        cursor.chunk_length = cursor.chunk.length;
    }

    return cursor.chunk.data[index - cursor.chunk_start];
}

BufferLine*, u32 locate_line_chunk(BufferLine* line, u64 index) {
    if index < line_buffer_length {
        return line, cast(u32, index);
    }

    assert(line.child != null);
    index -= line_buffer_length;
    child := line.child;
    while index >= line_buffer_length {
        child = child.next;
        assert(child != null);
        index -= line_buffer_length;
    }

    return child, cast(u32, index);
}

BufferLine* previous_line_chunk(BufferLine* line, BufferLine* chunk) #inline {
    if chunk == line return null;
    if chunk.previous != null return chunk.previous;
    return line;
}

BufferLine* next_line_chunk(BufferLine* line, BufferLine* chunk) #inline {
    if chunk == line return line.child;
    return chunk.next;
}

u8 get_char(BufferLine* line, u32 index) {
    if index >= line.length return 0;

    if index < line_buffer_length {
        return line.data[index];
    }

    assert(line.child != null);

    index -= line_buffer_length;
    child := line.child;
    while index >= line_buffer_length {
        child = child.next;
        assert(child != null);
        index -= line_buffer_length;
    }

    return child.data[index];
}

set_char(BufferLine* line, u32 index, u8 char) {
    if index < line_buffer_length {
        line.data[index] = char;
        return;
    }

    assert(line.child != null);

    index -= line_buffer_length;
    child := line.child;
    while index >= line_buffer_length {
        child = child.next;
        assert(child != null);
        index -= line_buffer_length;
    }

    child.data[index] = char;
}

u32, u32 get_current_position() {
    buffer_window, buffer := get_current_window_and_buffer();
    if buffer_window == null || buffer == null {
        return 0, 0;
    }

    line_number: u32 = clamp(buffer_window.line, 0, buffer.line_count - 1);
    line := get_buffer_line(buffer, line_number);

    cursor: u32;
    if line.length
        cursor = clamp_normal_cursor(line, buffer_window.cursor);

    return line_number, cursor;
}

adjust_start_line(BufferWindow* window) {
    workspace := get_workspace();
    adjust_start_line(window, workspace, !workspace.agent_data.display_thinking);
}

adjust_start_line(BufferWindow* window, Workspace* workspace, bool skip_thinking = false) {
    if window == null return;

    buffer := window.buffer;
    if buffer == null {
        window.line = 0;
        window.start_line = 0;
        return;
    }

    max_lines, scroll_offset := determine_max_lines_and_scroll_offset(window, workspace);
    if scroll_offset > max_lines {
        window.start_line = window.line;
        return;
    }

    window.start_line = clamp(window.start_line, 0, window.line);

    starting_line := buffer.lines;
    line_number := 0;
    while starting_line != null && line_number != window.start_line {
        starting_line = starting_line.next;
        line_number++;
    }

    if starting_line == null return;

    current_line := starting_line;
    max_chars := calculate_max_chars_per_line(window, workspace, buffer.line_count_digits);
    rendered_lines: u32;
    thinking := false;
    while current_line != null {
        if skip_thinking {
            if current_line.flags == BufferLineFlags.Thinking {
                if !thinking {
                    rendered_lines++;
                    thinking = true;
                }
            }
            else {
                thinking = false;
            }
        }

        if line_number == window.line {
            if !thinking {
                lines := calculate_rendered_lines(max_chars, utf8_char_count(current_line), utf8_column_at_byte(current_line, window.cursor));
                // Handle when the line takes up the whole screen
                if lines >= max_lines {
                    window.start_line = line_number;
                    return;
                }

                rendered_lines += lines;
            }
            break;
        }

        if !thinking {
            rendered_lines += calculate_rendered_lines(max_chars, utf8_char_count(current_line));
        }
        current_line = current_line.next;
        line_number++;
    }

    if rendered_lines <= scroll_offset {
        while starting_line.previous != null && rendered_lines <= scroll_offset {
            window.start_line--;
            starting_line = starting_line.previous;
            rendered_lines += calculate_rendered_lines(max_chars, utf8_char_count(starting_line));
        }
    }
    else if rendered_lines + scroll_offset > max_lines && current_line != null {
        // Check that there are more lines to scroll to
        end_line := current_line.next;
        rendered_lines_after_current: u32;
        while end_line != null {
            if skip_thinking {
                if end_line.flags == BufferLineFlags.Thinking {
                    if !thinking {
                        rendered_lines++;
                        thinking = true;
                    }
                }
                else {
                    thinking = false;
                }
            }

            if !thinking {
                rendered_lines_after_current += calculate_rendered_lines(max_chars, utf8_char_count(end_line));
            }
            end_line = end_line.next;

            if rendered_lines_after_current >= scroll_offset {
                break;
            }
        }

        allowed_scroll_offset := scroll_offset;
        if rendered_lines_after_current < scroll_offset {
            allowed_scroll_offset = rendered_lines_after_current;
        }

        thinking = skip_thinking && starting_line.flags == BufferLineFlags.Thinking;
        while starting_line != null && rendered_lines + allowed_scroll_offset > max_lines {
            window.start_line++;
            if skip_thinking {
                if thinking {
                    if starting_line.next != null && starting_line.next.flags != BufferLineFlags.Thinking {
                        thinking = false;
                        rendered_lines--;
                    }
                }
                else if starting_line.flags == BufferLineFlags.Thinking {
                    thinking = true;
                }
                else {
                    rendered_lines -= calculate_rendered_lines(max_chars, utf8_char_count(starting_line));
                }
            }
            else {
                rendered_lines -= calculate_rendered_lines(max_chars, utf8_char_count(starting_line));
            }
            starting_line = starting_line.next;
        }
    }
}

calculate_line_digits(Buffer* buffer) {
    digit_count: u32 = 1;
    value := 10;
    while value <= buffer.line_count {
        value *= 10;
        digit_count++;
    }
    buffer.line_count_digits = digit_count;
}

bool is_whitespace(u32 char) #inline {
    switch char {
        case ' ';
        case '\t';
        case '\r';
        case '\n';
            return true;
    }

    return false;
}

bool is_whitespace(u8 char) {
    switch char {
        case ' ';
        case '\t';
        case '\r';
        case '\n';
            return true;
    }

    return false;
}

trim_whitespace_from_end(string* value) {
    while value.length {
        if is_whitespace(value.data[value.length - 1]) {
            value.length--;
        }
        else {
            break;
        }
    }
}

#private

// Buffer list functions
string get_scratch_buffer_title() {
    return "Scratch";
}

Buffer* find_buffer_in_range(Buffer* start, Buffer* end, u64 path_hash, string relative_path, bool include_closed = false) {
    buffer := start;
    while buffer != null && buffer != end {
        if buffer.path_hash == path_hash {
            lock_buffer_read(buffer);
            matches := (include_closed || !buffer.closed) && buffer.relative_path == relative_path;
            unlock_buffer_read(buffer);
            if matches {
                return buffer;
            }
        }
        buffer = buffer.next;
    }

    return null;
}

remove_buffer_from_editor_window(Workspace* workspace, EditorWindow* editor_window, Buffer* buffer) {
    removed := false;
    previous: BufferWindow*;
    current := editor_window.buffer_window;
    while current {
        next := current.next;
        if !current.is_static_window && current.buffer == buffer {
            if previous {
                previous.next = next;
            }
            else {
                editor_window.buffer_window = next;
            }

            if next {
                if previous != null && !previous.is_static_window {
                    next.previous = previous;
                }
                else {
                    next.previous = null;
                }
            }

            free_allocation(current);
            removed = true;
        }
        else {
            previous = current;
        }
        current = next;
    }

    if removed && editor_window.displayed && editor_window.buffer_window == null {
        editor_window.buffer_window = allocate_buffer_window(&workspace.scratch_buffer, null);
    }
}

Array<ListEntry> get_open_buffers() {
    return buffer_entries;
}

int get_open_buffer_count() {
    workspace := get_workspace();
    return workspace.buffers_count;
}

get_buffer(int thread, JobData data) {
    request := cast(SelectedEntryRequest*, data.pointer);
    defer free_allocation(request);

    key := request.key;
    if key >= 0 && key < buffer_list_items.length {
        buffer := buffer_list_items[key];
        if buffer != null {
            lock_buffer_read(buffer);
            is_closed := buffer.closed;
            unlock_buffer_read(buffer);
            if !is_closed {
                set_pending_selected_entry(request.request_id, buffer, false);
            }
        }
    }
}

change_buffer_filter(string filter) {
    workspace := get_workspace();
    buffer_count := workspace.buffers_count;
    if buffer_count > buffer_entries_reserved {
        while buffer_entries_reserved < buffer_count {
            buffer_entries_reserved += buffer_entries_block_size;
        }

        reallocate_array(&buffer_entries, buffer_entries_reserved);
        reallocate_array(&buffer_list_items, buffer_entries_reserved);
    }

    buffer_entries.length = 0;
    buffer_list_items.length = 0;

    empty_filter := string_is_empty(filter);
    buffer := workspace.scratch_buffer.next;
    while buffer != null && buffer_entries.length < buffer_entries_reserved {
        lock_buffer_read(buffer);
        relative_path := buffer.relative_path;
        matches := !buffer.closed && (empty_filter || string_contains(relative_path, filter, false));
        unlock_buffer_read(buffer);

        if matches {
            entry_index := buffer_entries.length;
            buffer_list_items[entry_index] = buffer;
            buffer_list_items.length++;
            buffer_entries[entry_index] = {
                key = entry_index;
                name = relative_path;
            }
            buffer_entries.length++;
        }

        buffer = buffer.next;
    }
}

open_buffer(int key) {
    if key < 0 || key >= buffer_list_items.length return;

    workspace := get_workspace();
    open_buffer_window(workspace, buffer_list_items[key]);
}

buffer_entries: Array<ListEntry>;
buffer_list_items: Array<Buffer*>;
buffer_entries_reserved := 0;
buffer_entries_block_size := 10; #const

scratch_window: BufferWindow;

// Hex view functions
bytes_per_line := 16; #const

move_hex_view_cursor(BufferWindow* buffer_window, Buffer* buffer, BufferLine* line, bool left, int byte_changes) {
    buffer_window.cursor = clamp(buffer_window.cursor, 0, line.length);

    if left {
        while line != null && byte_changes > 0 {
            if buffer_window.cursor - byte_changes >= 0 {
                buffer_window.cursor -= byte_changes;
                byte_changes = 0;
            }
            else if line.previous {
                byte_changes -= buffer_window.cursor + 1;
                buffer_window.cursor = line.previous.length;
                buffer_window.line--;
            }
            else {
                byte_changes = 0;
            }

            line = line.previous;
        }
    }
    else {
        while line != null && byte_changes > 0 {
            if buffer_window.cursor + byte_changes <= line.length {
                buffer_window.cursor += byte_changes;
                byte_changes = 0;
            }
            else if line.next {
                byte_changes -= line.length - buffer_window.cursor + 1;
                buffer_window.cursor = 0;
                buffer_window.line++;
            }
            else {
                byte_changes = 0;
            }

            line = line.next;
        }
    }

    adjust_start_byte(buffer_window, buffer);
}

adjust_start_byte(BufferWindow* buffer_window, Buffer* buffer) {
    max_lines, _ := determine_max_lines_and_scroll_offset(buffer_window);
    max_bytes := max_lines * bytes_per_line;

    current_byte, current_line: u32;

    line := buffer.lines;
    while line != null {
        if current_line == buffer_window.line {
            if buffer_window.cursor > line.length {
                buffer_window.cursor = line.length;
                if line.next == null {
                    buffer_window.cursor--;
                }
            }
            current_byte += buffer_window.cursor;
            break;
        }
        else {
            current_byte += line.length + 1;
        }

        current_line++;
        line = line.next;
    }

    if buffer_window.start_byte > current_byte {
        while buffer_window.start_byte > current_byte {
            buffer_window.start_byte -= bytes_per_line;
        }
    }
    else if buffer_window.start_byte + max_bytes <= current_byte {
        while buffer_window.start_byte + max_bytes <= current_byte {
            buffer_window.start_byte += bytes_per_line;
        }
    }
}

bool add_byte_to_line(u8 byte, int* bytes, Array<u8> byte_line, int* byte_column, float x, float* y, u32* available_lines_to_render, u32 start_byte, bool cursor, int* cursor_column) {
    if *bytes < start_byte {
        *bytes = *bytes + 1;
        return true;
    }

    if *available_lines_to_render == 0
        return false;

    if *byte_column == byte_line.length {
        draw_byte_line(*bytes, byte_line, *byte_column, *cursor_column, x, *y);
        *available_lines_to_render = *available_lines_to_render - 1;
        *y = *y - global_font_config.line_height;
        *byte_column = 0;
        *cursor_column = -1;

        if *available_lines_to_render == 0
            return false;
    }

    if cursor {
        *cursor_column = *byte_column;
    }

    byte_line[*byte_column] = byte;
    *byte_column = *byte_column + 1;
    *bytes = *bytes + 1;
    return true;
}

draw_byte_line(int total_bytes, Array<u8> byte_line, int bytes_in_line, int cursor, float x, float y) {
    byte_string_buffer: Array<u8>[2];
    byte_string: string = { length = 2; data = byte_string_buffer.data; }

    start_byte := total_bytes - bytes_in_line;
    render_text(settings.font_size, x, y, appearance.font_color, vec4(), "0x%:", int_format(start_byte, 16, 8));
    x += global_font_config.quad_advance * 12;
    x_end := x + global_font_config.quad_advance * 3 * bytes_per_line;

    each i in bytes_in_line {
        byte := byte_line[i];
        byte_string[0] = to_hex_char((byte & 0xF0) >> 4);
        byte_string[1] = to_hex_char(byte & 0x0F);

        ascii_string: string = { length = 1; data = &byte; }
        if byte < ' ' || byte > '~' {
            byte = '.';
        }

        if i == cursor {
            render_text(byte_string, settings.font_size, x, y, appearance.cursor_font_color, appearance.cursor_color);
            render_text(ascii_string, settings.font_size, x_end, y, appearance.cursor_font_color, appearance.cursor_color);
        }
        else {
            render_text(byte_string, settings.font_size, x, y, appearance.font_color, vec4());
            render_text(ascii_string, settings.font_size, x_end, y, appearance.font_color, vec4());
        }

        x += global_font_config.quad_advance * 3;
        x_end += global_font_config.quad_advance;
    }
}

u8 to_hex_char(u8 value) {
    if value < 10 return value + '0';
    return value + '7';
}

// BufferWindow and Buffer support functions
BufferWindow* open_or_create_buffer_window(Buffer* buffer, BufferWindow* stack_top) {
    if stack_top != null && stack_top.buffer == buffer
        return stack_top;

    buffer_window := stack_top;
    while buffer_window {
        if buffer_window.buffer == buffer {
            if buffer_window.next {
                buffer_window.next.previous = buffer_window.previous;
            }
            if buffer_window.previous {
                buffer_window.previous.next = buffer_window.next;
            }

            buffer_window.next = stack_top;
            if stack_top {
                stack_top.previous = buffer_window;
            }

            return buffer_window;
        }

        buffer_window = buffer_window.next;
    }

    return allocate_buffer_window(buffer, stack_top);
}

BufferWindow* allocate_buffer_window(Buffer* buffer, BufferWindow* next) {
    buffer_window := new<BufferWindow>();
    buffer_window.buffer = buffer;
    buffer_window.next = next;
    if next {
        next.previous = buffer_window;
    }

    return buffer_window;
}

BufferWindow* copy_buffer_window_stack(BufferWindow* source) {
    if source == null return null;

    buffer_window := new<BufferWindow>();
    stack_top := buffer_window;
    while true {
        buffer_window.cursor = source.cursor;
        buffer_window.line = source.line;
        buffer_window.start_line = source.start_line;
        buffer_window.buffer = source.buffer;

        source = source.next;
        if source == null
            break;

        next := new<BufferWindow>();
        buffer_window.next = next;
        next.previous = buffer_window;
        buffer_window = next;
    }

    return stack_top;
}

BufferLine* move_to_next_non_whitespace(BufferWindow* window, BufferLine* line, u32 cursor) {
    while true {
        char_found := false;
        while cursor < line.length {
            char := get_char(line, cursor);
            if !is_whitespace(char) {
                char_found = true;
                break;
            }
            cursor++;
        }

        if char_found || line.next == null
            break;

        window.line++;
        cursor = 0;
        line = line.next;
    }

    window.cursor = cursor;
    return line;
}

// Removes whitespace from the end of line, returns true if the line is now empty
bool trim_line(BufferLine* line) {
    actual_length: u32;
    each i in line.length {
        char := get_char(line, i);
        if !is_whitespace(char) {
            actual_length = i + 1;
        }
    }

    delete_from_line(line, actual_length, line.length - 1);
    return actual_length == 0;
}

u32 clamp_normal_cursor(BufferLine* line, u32 cursor) #inline {
    if line == null || line.length == 0 return 0;
    last := utf8_prev_char(line, cast(u32, line.length));
    if cursor >= last return last;
    return utf8_align_cursor(line, cursor);
}

bool is_text_character(u32 codepoint) {
    if codepoint >= '0' && codepoint <= '9'
        return true;

    if codepoint >= 'A' && codepoint <= 'Z'
        return true;

    if codepoint >= 'a' && codepoint <= 'z'
        return true;

    if codepoint == '_'
        return true;

    return codepoint >= 0x80;
}

BufferLine* get_next_line_with_text(BufferLine* line) {
    assert(line != null);

    line = line.next;
    while line {
        if !trim_line(line) {
            return line;
        }
        line = line.next;
    }

    return line;
}

// Functions for merging/deleting lines
merge_lines(Buffer* buffer, BufferLine* start_line, BufferLine* end_line, u32 end_start_line, u32 beginning_end_line, bool delete_end_cursor = true, bool joining = false) {
    start_line.length = end_start_line;
    if beginning_end_line < end_line.length {
        if joining {
            beginning_end_line = 0;
            while beginning_end_line < end_line.length {
                if get_char(end_line, beginning_end_line) != ' '
                    break;

                beginning_end_line++;
            }

            if end_line.length - beginning_end_line {
                add_text_to_end_of_line(start_line, " ");
                end_start_line++;
            }
        }
        else {
            if delete_end_cursor {
                beginning_end_line = utf8_next_char(end_line, beginning_end_line);
            }
        }

        if end_start_line < start_line.length {
            delete_from_line(start_line, end_start_line, start_line.length - 1);
        }

        copy_length := end_line.length - beginning_end_line;
        if copy_length {
            if end_line.length <= line_buffer_length {
                add_text_to_end_of_line(start_line, end_line.data.data + beginning_end_line, copy_length);
            }
            else {
                if beginning_end_line < line_buffer_length {
                    copy_section := line_buffer_length - beginning_end_line;
                    add_text_to_end_of_line(start_line, end_line.data.data + beginning_end_line, copy_section);
                }

                child := end_line.child;
                index := line_buffer_length;
                while child {
                    if beginning_end_line <= index {
                        add_text_to_end_of_line(start_line, child.data.data, child.length);
                    }
                    else if beginning_end_line < index + child.length {
                        start := beginning_end_line - index;
                        copy_section := child.length - start;
                        add_text_to_end_of_line(start_line, child.data.data + start, copy_section);
                    }
                    child = child.next;
                    index += line_buffer_length;
                }
            }
        }
    }

    if start_line.next != end_line {
        line_to_free := start_line.next;
        while line_to_free != end_line {
            line_to_free = line_to_free.next;
            free_line_and_children(line_to_free.previous);
            buffer.line_count--;
        }
    }

    start_line.next = end_line.next;
    if start_line.next
        start_line.next.previous = start_line;
    else
        buffer.last_line = start_line;

    free_line_and_children(end_line);
    buffer.line_count--;

    mark_buffer_changed(buffer);
    calculate_line_digits(buffer);
}

delete_lines(BufferWindow* buffer_window, Buffer* buffer, u32 start_line, u32 end_line, bool delete_all, bool indent = true, bool copy = true) {
    if copy {
        copy_lines(buffer_window, buffer, start_line, end_line);
    }

    line := get_buffer_line(buffer, start_line);
    if start_line == end_line {
        if delete_all {
            if line.previous == null {
                if line.next == null {
                    delete_from_line(line, 0, line.length - 1);
                    buffer_window.cursor = 0;
                    return;
                }
                else {
                    buffer.lines = line.next;
                    line.next.previous = null;
                }
            }
            else {
                line.previous.next = line.next;
                if line.next {
                    line.next.previous = line.previous;
                }
                else {
                    buffer.last_line = line.previous;
                }
            }

            free_line_and_children(line);
            buffer.line_count--;

            mark_buffer_changed(buffer);
            calculate_line_digits(buffer);
            adjust_start_line(buffer_window);
        }
        else {
            delete_from_line(line, 0, line.length - 1);
            buffer_window.cursor = 0;
        }
    }
    else {
        buffer_window.line = start_line;
        if !delete_all {
            delete_from_line(line, 0, line.length - 1);
            buffer_window.cursor = 0;
        }

        delete_lines_in_range(buffer, line, end_line - start_line, delete_all);

        calculate_line_digits(buffer);
        adjust_start_line(buffer_window);
    }

    if !delete_all && indent {
        indent_line(buffer_window, buffer, line);
    }
}

// Formatting helpers
bool indent_line(BufferWindow* buffer_window, Buffer* buffer, BufferLine* line) {
    indent_length := 0;
    parsing_indents := true;
    has_open_brace := false;
    has_char_after_open_brace := false;

    line_to_copy_indentation := line.previous;
    while line_to_copy_indentation {
        if line_to_copy_indentation.length
            break;

        line_to_copy_indentation = line_to_copy_indentation.previous;
    }

    if line_to_copy_indentation == null {
        line_to_copy_indentation = line.next;
        while line_to_copy_indentation {
            if line_to_copy_indentation.length
                break;

            line_to_copy_indentation = line_to_copy_indentation.next;
        }
    }

    if line_to_copy_indentation {
        each i in line_to_copy_indentation.length {
            char := get_char(line_to_copy_indentation, i);
            if parsing_indents {
                if char == ' ' {
                    indent_length++;
                }
                else {
                    parsing_indents = false;
                }
            }

            if !parsing_indents {
                if char == '{' {
                    has_open_brace = true;
                }
                else if has_open_brace {
                    if char == '}' {
                        has_open_brace = false;
                        has_char_after_open_brace = false;
                    }
                    else if char != ' ' {
                        has_char_after_open_brace = true;
                    }
                }
            }
        }
    }

    cursor := indent_length;
    added_line := false;
    if has_open_brace {
        first_char_is_close_brace := false;
        each i in line.length {
            char := get_char(line, i);
            if char != ' ' {
                first_char_is_close_brace = char == '}';
                break;
            }
        }

        if first_char_is_close_brace {
            if !has_char_after_open_brace {
                added_line = true;
                new_line := add_new_line(buffer_window, buffer, line, true, false);
                indent_line(buffer_window, new_line, indent_length + settings.tab_size);
                cursor += settings.tab_size;
            }
        }
        else {
            indent_length += settings.tab_size;
            cursor += settings.tab_size;
        }
    }

    if indent_length {
        indent_line(buffer_window, line, indent_length);
    }

    buffer_window.cursor = cursor;

    return added_line;
}

indent_line(BufferWindow* buffer_window, BufferLine* line, u32 indent_length) {
    indent_string := create_empty_string(indent_length);
    add_text_to_line(buffer_window, line, indent_string);
}

// Movement helpers
scroll_buffer(Workspace* workspace, BufferWindow* window, bool up, u32 line_changes = 3) {
    buffer := window.buffer;
    if buffer == null {
        window.line = 0;
        window.start_line = 0;
        return;
    }
    if buffer.hex_view {
        window.line = clamp(window.line, 0, buffer.line_count - 1);
        line := get_buffer_line(buffer, window.line);
        byte_changes := line_changes * bytes_per_line;
        move_hex_view_cursor(window, buffer, line, up, byte_changes);
        return;
    }

    if up window.start_line -= line_changes;
    else  window.start_line += line_changes;

    window.start_line = clamp(window.start_line, 0, buffer.line_count - 1);
    window.line = clamp(window.line, window.start_line, buffer.line_count - 1);

    if buffer.hex_view {
        line := get_buffer_line(buffer, window.line);
        byte_changes := line_changes * bytes_per_line;
        move_hex_view_cursor(window, buffer, line, up, byte_changes);
        return;
    }

    max_lines, scroll_offset := determine_max_lines_and_scroll_offset(window);
    if scroll_offset > max_lines {
        window.line = window.start_line;
        return;
    }

    starting_line := buffer.lines;
    line_number := 0;
    while starting_line != null && line_number != window.start_line {
        starting_line = starting_line.next;
        line_number++;
    }

    current_line := starting_line;
    max_chars := calculate_max_chars_per_line(window, buffer.line_count_digits);
    rendered_lines: u32;
    while current_line != null {
        if line_number == window.line {
            rendered_lines += calculate_rendered_lines(max_chars, current_line.length, window.cursor);
            break;
        }

        rendered_lines += calculate_rendered_lines(max_chars, current_line.length);
        current_line = current_line.next;
        line_number++;
    }

    if !up {
        if rendered_lines <= scroll_offset {
            while current_line.next != null && rendered_lines <= scroll_offset {
                window.line++;
                current_line = current_line.next;
                rendered_lines += calculate_rendered_lines(max_chars, current_line.length, window.cursor);
            }
        }
        return;
    }

    if rendered_lines + scroll_offset > max_lines && current_line != null {
        // Check that there are more lines to scroll to
        end_line := current_line.next;
        rendered_lines_after_current: u32;
        while end_line != null {
            rendered_lines_after_current += calculate_rendered_lines(max_chars, end_line.length);
            end_line = end_line.next;

            if rendered_lines + rendered_lines_after_current > max_lines {
                break;
            }
        }

        if rendered_lines + rendered_lines_after_current > max_lines {
            while current_line != null && rendered_lines + scroll_offset > max_lines {
                window.line--;
                rendered_lines -= calculate_rendered_lines(max_chars, current_line.length, window.cursor);
                current_line = current_line.previous;
            }
        }
    }
}

u32 calculate_rendered_lines(u32 max_chars, u32 line_length, u32 cursor = 0) {
    if line_length == 0 return 1;

    if cursor >= line_length line_length++;

    lines := line_length / max_chars;
    if line_length % max_chars lines++;

    return lines;
}

u32 get_max_chars_per_line(BufferWindow* window) {
    if window == null || window.buffer == null return 0;

    return calculate_max_chars_per_line(window, window.buffer.line_count_digits);
}

u32 calculate_max_chars_per_line(BufferWindow* window, u32 digits) {
    workspace := get_workspace();
    return calculate_max_chars_per_line(window, workspace, digits);
}

u32 calculate_max_chars_per_line(BufferWindow* window, Workspace* workspace, u32 digits) {
    if workspace.diff_data.displayed {
        return global_font_config.max_chars_per_line - digits - 1;
    }

    if window == get_debugger_window(workspace) {
        return global_font_config.max_chars_per_line - digits - 1;
    }

    both_windows_open := workspace.left_window.displayed && workspace.right_window.displayed;
    if !both_windows_open || window == get_run_window(workspace) || window == get_terminal_window(workspace) {
        return global_font_config.max_chars_per_line_full - digits - 1;
    }

    return global_font_config.max_chars_per_line - digits - 1;
}

u32, u32 determine_max_lines_and_scroll_offset(BufferWindow* buffer_window) {
    workspace := get_workspace();
    return determine_max_lines_and_scroll_offset(buffer_window, workspace);
}

u32, u32 determine_max_lines_and_scroll_offset(BufferWindow* buffer_window, Workspace* workspace) {
    if workspace.diff_data.displayed {
        return global_font_config.max_lines_without_bottom_window, settings.scroll_offset;
    }

    debugger_window := get_debugger_window(workspace);
    run_window := get_run_window(workspace);
    terminal_window := get_terminal_window(workspace);

    if debugger_window == null && run_window == null && terminal_window == null {
        return global_font_config.max_lines_without_bottom_window, settings.scroll_offset;
    }

    if debugger_window == buffer_window || run_window == buffer_window || terminal_window == buffer_window {
        return global_font_config.bottom_window_max_lines, 0;
    }

    return global_font_config.max_lines_with_bottom_window, settings.scroll_offset;
}

struct EnumLineMatch {
    matched: bool;
    name_end_byte: u32;
    name_end_column: u32;
    equals_byte: u32;
    value_start_byte: u32;
}

bool is_enum_name_start(u8 character) #inline {
    return (character >= 'A' && character <= 'Z') || (character >= 'a' && character <= 'z') || character == '_' || character >= 0x80;
}

bool is_enum_name_character(u8 character) #inline {
    return is_enum_name_start(character) || (character >= '0' && character <= '9');
}

EnumLineMatch parse_enum_line(BufferLine* line) {
    result: EnumLineMatch;
    if line == null || line.length == 0 return result;

    index: u32 = 0;
    while index < line.length {
        character := get_char(line, index);
        if character != ' ' && character != '\t' break;
        index++;
    }

    if index >= line.length || !is_enum_name_start(get_char(line, index)) {
        return result;
    }

    index++;
    while index < line.length && is_enum_name_character(get_char(line, index)) {
        index++;
    }
    name_end_byte := index;

    while index < line.length {
        character := get_char(line, index);
        if character != ' ' && character != '\t' break;
        index++;
    }

    if index >= line.length || get_char(line, index) != '=' {
        return result;
    }
    equals_byte := index;
    index++;

    if index < line.length && get_char(line, index) == '=' {
        return result;
    }

    while index < line.length {
        character := get_char(line, index);
        if character != ' ' && character != '\t' break;
        index++;
    }

    if index >= line.length {
        return result;
    }

    value_first_character := get_char(line, index);
    if value_first_character == ';' || value_first_character == ',' || value_first_character == '=' {
        return result;
    }

    result = {
        matched = true;
        name_end_byte = name_end_byte;
        name_end_column = utf8_column_at_byte(line, name_end_byte);
        equals_byte = equals_byte;
        value_start_byte = index;
    }
    return result;
}

bool is_enum_line_aligned(BufferLine* line, EnumLineMatch match, u32 spaces_before_equals) {
    if match.equals_byte != match.name_end_byte + spaces_before_equals {
        return false;
    }

    if match.value_start_byte != match.equals_byte + 2 {
        return false;
    }

    if get_char(line, match.equals_byte + 1) != ' ' {
        return false;
    }

    each offset in spaces_before_equals {
        if get_char(line, match.name_end_byte + offset) != ' ' {
            return false;
        }
    }

    return true;
}
