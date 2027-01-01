enum DiffLineKind : u8 {
    Context;
    Added;
    Removed;
    Filler;
}

struct DiffRow {
    left_line_number: u32;
    right_line_number: u32;
    left_kind: DiffLineKind;
    right_kind: DiffLineKind;
}

struct DiffHunk {
    start_row: u32;
    end_row: u32;
    old_start: u32;
    new_start: u32;
}

struct PendingDiff {
    request_id: u64;
    has_changes: bool;
    error_message: string;
    error_allocated: bool;
    relative_path: string;
    source_buffer: Buffer*;
    source_line: u32;
    left_buffer: Buffer*;
    right_buffer: Buffer*;
    rows: Array<DiffRow>;
    hunks: Array<DiffHunk>;
    left_line_count: u32;
    right_line_count: u32;
}

struct DiffData {
    displayed: bool;
    loading: bool;
    selected_window: SelectedWindow;
    relative_path: string;
    source_buffer: Buffer*;
    left_buffer: Buffer*;
    right_buffer: Buffer*;
    left_window: BufferWindow;
    right_window: BufferWindow;
    rows: Array<DiffRow>;
    hunks: Array<DiffHunk>;
    left_line_count: u32;
    right_line_count: u32;
    request_id: u64;
    mutex: Semaphore;
    has_pending: bool;
    pending: PendingDiff;
}

string, bool open_diff_for_current_buffer() {
    workspace := get_workspace();
    if workspace.diff_data.displayed {
        return empty_string, false;
    }

    if workspace.local_settings.source_control == SourceControl.None {
        return "No source control configured for this workspace", false;
    }

    buffer_window, buffer := get_current_window_and_buffer();
    if buffer_window == null || buffer == null || buffer.is_scratch || buffer_window.is_static_window || string_is_empty(buffer.relative_path) {
        return "Cannot diff current buffer", false;
    }

    if buffer.is_binary {
        return "Cannot diff binary file", false;
    }

    if buffer.has_changes {
        saved, saved_lines, saved_bytes, save_file := save_buffer(buffer);
        if !saved {
            error_result := format_string("Unable to save file \"%\" before diffing", allocate, save_file);
            return error_result, true;
        }
    }

    request := new<DiffRequest>();
    request.workspace = workspace;
    request.source_buffer = buffer;
    request.source_line = buffer_window.line + 1;
    request.syntax = buffer.syntax;
    request.relative_path = copy_string(buffer.relative_path);
    request.directory = copy_string(workspace.directory);

    semaphore_wait(&workspace.diff_data.mutex);
    workspace.diff_data.request_id++;
    request.request_id = workspace.diff_data.request_id;
    workspace.diff_data.loading = true;
    semaphore_release(&workspace.diff_data.mutex);

    job_data: JobData;
    job_data.pointer = request;
    queue_work(load_diff_view_job, job_data);

    return empty_string, false;
}

bool close_diff_view() {
    workspace := get_workspace();
    return close_diff_view(workspace);
}

bool close_diff_view(Workspace* workspace) {
    if !workspace.diff_data.displayed {
        return false;
    }

    clear_active_diff_data(&workspace.diff_data);
    edit_mode = EditMode.Normal;
    reset_key_command();
    reset_post_movement_command();
    return true;
}

free_diff_data(Workspace* workspace) {
    semaphore_wait(&workspace.diff_data.mutex);
    workspace.diff_data.request_id++;
    workspace.diff_data.loading = false;
    if workspace.diff_data.has_pending {
        free_pending_diff(&workspace.diff_data.pending);
        workspace.diff_data.has_pending = false;
    }
    semaphore_release(&workspace.diff_data.mutex);

    clear_active_diff_data(&workspace.diff_data);
}

bool is_diff_view_displayed(Workspace* workspace = null) {
    if workspace == null {
        workspace = get_workspace();
    }
    return workspace.diff_data.displayed;
}

BufferWindow* get_active_diff_window(Workspace* workspace) {
    if workspace.diff_data.selected_window == SelectedWindow.Left {
        return &workspace.diff_data.left_window;
    }
    return &workspace.diff_data.right_window;
}

switch_diff_window(SelectedWindow window) {
    workspace := get_workspace();
    if !workspace.diff_data.displayed return;

    sync_diff_windows(workspace);
    workspace.diff_data.selected_window = window;

    active_window := get_active_diff_window(workspace);
    if active_window.buffer != null {
        line := get_buffer_line(active_window.buffer, active_window.line);
        if line != null && line.length > 0 {
            if active_window.cursor >= line.length {
                active_window.cursor = cast(u32, line.length - 1);
            }
        }
        else {
            active_window.cursor = 0;
        }
    }

    reset_key_command();
    reset_post_movement_command();
    edit_mode = EditMode.Normal;
}

bool handle_diff_press(PressState state, KeyCode code, ModCode mod, string char) {
    workspace := get_workspace();
    if !workspace.diff_data.displayed return false;

    if code == KeyCode.Enter && mod == ModCode.None && edit_mode == EditMode.Normal {
        jump_to_diff_source_line(workspace);
        return true;
    }

    return false;
}

move_to_diff_hunk(bool next) {
    workspace := get_workspace();
    if !workspace.diff_data.displayed return;

    diff := &workspace.diff_data;
    if diff.hunks.length == 0 return;

    active_window := get_active_diff_window(workspace);
    current_row := active_window.line;

    target_row: u32 = diff.hunks[0].start_row;
    if next {
        low: s64 = 0;
        high: s64 = diff.hunks.length;
        while low < high {
            middle := low + (high - low) / 2;
            if diff.hunks[middle].start_row <= current_row {
                low = middle + 1;
            }
            else {
                high = middle;
            }
        }
        if low < diff.hunks.length {
            target_row = diff.hunks[low].start_row;
        }
        else {
            target_row = diff.hunks[0].start_row;
        }
    }
    else {
        low: s64 = 0;
        high: s64 = diff.hunks.length;
        while low < high {
            middle := low + (high - low) / 2;
            if diff.hunks[middle].start_row < current_row {
                low = middle + 1;
            }
            else {
                high = middle;
            }
        }
        if low > 0 {
            target_row = diff.hunks[low - 1].start_row;
        }
        else {
            target_row = diff.hunks[diff.hunks.length - 1].start_row;
        }
    }

    center_diff_window_on_row(workspace, target_row);
}

bool draw_diff_view() {
    workspace := get_workspace();
    apply_pending_diff(workspace);

    if !workspace.diff_data.displayed || !is_font_ready(settings.font_size) {
        return false;
    }

    diff := &workspace.diff_data;
    if diff.left_buffer == null || diff.right_buffer == null || diff.rows.length == 0 {
        return false;
    }

    sync_diff_windows(workspace);

    draw_divider(true);

    initial_y := 1.0 - global_font_config.first_line_offset;
    max_lines := global_font_config.max_lines_without_bottom_window;

    // Draw status bar backgrounds for both panes
    left_info_quad: QuadInstanceData = {
        color = appearance.current_line_color;
        position = {
            x = -0.5;
            y = initial_y - max_lines * global_font_config.line_height + global_font_config.block_y_offset;
            z = 0.2;
        }
        flags = QuadFlags.Solid;
        width = 1.0;
        height = global_font_config.line_height;
    }
    draw_quad(&left_info_quad, 1);

    right_info_quad: QuadInstanceData = {
        color = appearance.current_line_color;
        position = {
            x = 0.5;
            y = initial_y - max_lines * global_font_config.line_height + global_font_config.block_y_offset;
            z = 0.2;
        }
        flags = QuadFlags.Solid;
        width = 1.0;
        height = global_font_config.line_height;
    }
    draw_quad(&right_info_quad, 1);

    left_buffer := diff.left_buffer;
    right_buffer := diff.right_buffer;
    left_window := &diff.left_window;
    right_window := &diff.right_window;

    left_selected := diff.selected_window == SelectedWindow.Left;
    right_selected := diff.selected_window == SelectedWindow.Right;

    start_row: u32 = clamp(left_window.start_line, 0, cast(u32, diff.rows.length - 1));
    cursor_row: u32 = clamp(left_window.line, 0, cast(u32, diff.rows.length - 1));

    left_digits := left_buffer.line_count_digits;
    right_digits := right_buffer.line_count_digits;
    left_max_chars := global_font_config.max_chars_per_line - left_digits - 1;
    right_max_chars := global_font_config.max_chars_per_line - right_digits - 1;

    visual_start_row, visual_end_row := -1;
    switch edit_mode {
        case EditMode.Visual;
        case EditMode.VisualLine;
        case EditMode.VisualBlock; {
            visual_start_row = cast(int, visual_mode_data.line);
            visual_end_row = cast(int, cursor_row);
            if cast(int, cursor_row) < cast(int, visual_mode_data.line) {
                visual_start_row = cast(int, cursor_row);
                visual_end_row = cast(int, visual_mode_data.line);
            }
        }
    }

    left_render_state := init_render_line_state(left_buffer);
    right_render_state := init_render_line_state(right_buffer);

    left_line := get_window_start_line(left_window, left_buffer, start_row);
    right_line := get_window_start_line(right_window, right_buffer, start_row);

    if start_row > 0 {
        prepare_render_at_line(left_buffer, &left_render_state, start_row, left_line);
        prepare_render_at_line(right_buffer, &right_render_state, start_row, right_line);
    }

    added_background_color := appearance.syntax_colors[cast(u8, SyntaxColor.Green)];
    added_background_color.w = 0.2;

    removed_background_color := appearance.syntax_colors[cast(u8, SyntaxColor.Red)];
    removed_background_color.w = 0.2;

    filler_background_color := appearance.current_line_color;
    filler_background_color.w = 0.5;

    available_lines := max_lines;
    row_index := start_row;
    y := initial_y;

    left_cursor_column: u32;
    right_cursor_column: u32;

    while left_line != null && right_line != null && row_index < diff.rows.length && available_lines > 0 {
        row := diff.rows[row_index];

        left_cursor, right_cursor := -1;
        left_visual_start, left_visual_end := -1;
        right_visual_start, right_visual_end := -1;

        if row_index == cursor_row {
            if left_selected {
                left_cursor = compute_diff_cursor(left_line, left_window.cursor);
                if left_cursor >= 0 {
                    left_cursor_column = utf8_column_at_byte(left_line, cast(u32, left_cursor));
                }
            }
            if right_selected {
                right_cursor = compute_diff_cursor(right_line, right_window.cursor);
                if right_cursor >= 0 {
                    right_cursor_column = utf8_column_at_byte(right_line, cast(u32, right_cursor));
                }
            }
        }

        if visual_start_row >= 0 && cast(int, row_index) >= visual_start_row && cast(int, row_index) <= visual_end_row {
            if left_selected {
                left_visual_start, left_visual_end = compute_diff_visual_range(left_line, row_index, visual_start_row, visual_end_row, left_cursor, left_window.cursor);
            }
            else if right_selected {
                right_visual_start, right_visual_end = compute_diff_visual_range(right_line, row_index, visual_start_row, visual_end_row, right_cursor, right_window.cursor);
            }
        }

        left_wrapped := diff_rendered_line_count(left_max_chars, utf8_char_count(left_line));
        right_wrapped := diff_rendered_line_count(right_max_chars, utf8_char_count(right_line));
        row_visual_lines := left_wrapped;
        if right_wrapped > row_visual_lines {
            row_visual_lines = right_wrapped;
        }
        row_visual_lines = clamp(row_visual_lines, 1, available_lines);

        // Draw tinted diff backgrounds spanning the full paired row height
        switch row.left_kind {
            case DiffLineKind.Removed;
                draw_line_background_colored(-1.0, y, 0.0, removed_background_color, row_visual_lines, 0.25);
            case DiffLineKind.Filler;
                draw_line_background_colored(-1.0, y, 0.0, filler_background_color, row_visual_lines, 0.25);
        }

        switch row.right_kind {
            case DiffLineKind.Added;
                draw_line_background_colored(0.0, y, 1.0, added_background_color, row_visual_lines, 0.25);
            case DiffLineKind.Filler;
                draw_line_background_colored(0.0, y, 1.0, filler_background_color, row_visual_lines, 0.25);
        }

        left_draw_cursor_background := row.left_kind == DiffLineKind.Context;
        right_draw_cursor_background := row.right_kind == DiffLineKind.Context;
        left_lines_rendered := render_line(&left_render_state, left_line, -1.0, y, row.left_line_number, left_digits, left_max_chars, left_cursor, left_selected, 0.0, available_lines, left_visual_start, left_visual_end, false, false, left_draw_cursor_background);
        right_lines_rendered := render_line(&right_render_state, right_line, 0.0, y, row.right_line_number, right_digits, right_max_chars, right_cursor, right_selected, 1.0, available_lines, right_visual_start, right_visual_end, false, false, right_draw_cursor_background);

        rendered := row_visual_lines;
        if left_lines_rendered > rendered rendered = left_lines_rendered;
        if right_lines_rendered > rendered rendered = right_lines_rendered;
        if rendered > available_lines rendered = available_lines;

        y -= global_font_config.line_height * rendered;
        available_lines -= rendered;

        left_line = left_line.next;
        right_line = right_line.next;
        row_index++;
    }

    // Draw status bars
    status_y := initial_y - global_font_config.line_height * max_lines;
    current_row := diff.rows[cursor_row];

    draw_diff_status_bar(-1.0, 0.0, status_y, left_selected, diff.relative_path, "(before)", current_row.left_line_number, diff.left_line_count, left_cursor_column, 0, 0);

    current_hunk_index := find_current_hunk_index(diff, cursor_row);
    draw_diff_status_bar(0.0, 1.0, status_y, right_selected, diff.relative_path, "(after)", current_row.right_line_number, diff.right_line_count, right_cursor_column, current_hunk_index, cast(u32, diff.hunks.length));

    draw_command();
    return true;
}

#private

struct DiffRequest {
    workspace: Workspace*;
    source_buffer: Buffer*;
    source_line: u32;
    syntax: Syntax*;
    relative_path: string;
    directory: string;
    request_id: u64;
}

struct DiffRowBuilder {
    rows: Array<DiffRow>;
    count: u32;
    capacity: u32;
}

struct DiffHunkBuilder {
    hunks: Array<DiffHunk>;
    count: u32;
    capacity: u32;
}

append_diff_row(DiffRowBuilder* builder, DiffRow row) {
    if builder.count >= builder.capacity {
        new_capacity: u32 = 128;
        if builder.capacity > 0 {
            new_capacity = builder.capacity * 2;
        }
        new_size := size_of(DiffRow) * new_capacity;
        if builder.capacity == 0 {
            builder.rows.data = allocate(new_size);
        }
        else {
            old_size := size_of(DiffRow) * builder.capacity;
            builder.rows.data = reallocate(builder.rows.data, old_size, new_size);
        }
        builder.rows.length = cast(s64, new_capacity);
        builder.capacity = new_capacity;
    }

    builder.rows[builder.count] = row;
    builder.count++;
}

append_diff_hunk(DiffHunkBuilder* builder, DiffHunk hunk) {
    if builder.count >= builder.capacity {
        new_capacity: u32 = 16;
        if builder.capacity > 0 {
            new_capacity = builder.capacity * 2;
        }
        new_size := size_of(DiffHunk) * new_capacity;
        if builder.capacity == 0 {
            builder.hunks.data = allocate(new_size);
        }
        else {
            old_size := size_of(DiffHunk) * builder.capacity;
            builder.hunks.data = reallocate(builder.hunks.data, old_size, new_size);
        }
        builder.hunks.length = cast(s64, new_capacity);
        builder.capacity = new_capacity;
    }

    builder.hunks[builder.count] = hunk;
    builder.count++;
}

Buffer* create_empty_diff_buffer(Syntax* syntax) {
    buffer := new<Buffer>();
    buffer.read_only = true;
    buffer.syntax = syntax;
    buffer.line_count = 0;
    buffer.line_count_digits = 1;
    return buffer;
}

append_line_to_diff_buffer(Buffer* buffer, string text) {
    line := allocate_line();
    if text.length > 0 {
        add_text_to_end_of_line(line, text.data, cast(u32, text.length));
    }

    if buffer.lines == null {
        buffer.lines = line;
        buffer.last_line = line;
    }
    else {
        buffer.last_line.next = line;
        line.previous = buffer.last_line;
        buffer.last_line = line;
    }

    buffer.line_count++;
}

u32 compute_line_digits(u32 count) {
    if count < 10 return 1;
    digits: u32 = 0;
    value := count;
    while value > 0 {
        digits++;
        value /= 10;
    }
    return digits;
}

Array<string> split_file_lines_allocated(string content) {
    lines: Array<string>;
    if content.length == 0 {
        return lines;
    }

    line_count := 1;
    each i in content.length {
        if content[i] == '\n' {
            line_count++;
        }
    }

    // If file ends with a trailing newline, don't count an extra empty line at the end
    if content[content.length - 1] == '\n' {
        line_count--;
    }

    if line_count <= 0 {
        return lines;
    }

    array_resize(&lines, line_count, allocate);

    index := 0;
    start := 0;
    each i in content.length {
        if content[i] == '\n' {
            end := i;
            if end > start && content[end - 1] == '\r' {
                end--;
            }
            if index < line_count {
                lines[index] = {
                    length = end - start;
                    data = content.data + start;
                }
                index++;
            }
            start = i + 1;
        }
    }

    if index < line_count {
        end := content.length;
        if end > start && content[end - 1] == '\r' {
            end--;
        }
        lines[index] = {
            length = end - start;
            data = content.data + start;
        }
    }

    return lines;
}

bool parse_unsigned_number(string text, s64* index, u32* value) {
    i := *index;
    if i >= text.length || text[i] < '0' || text[i] > '9' {
        return false;
    }

    result: u32 = 0;
    while i < text.length && text[i] >= '0' && text[i] <= '9' {
        result = result * 10 + cast(u32, text[i] - '0');
        i++;
    }

    *index = i;
    *value = result;
    return true;
}

bool parse_hunk_header(string line, u32* old_start, u32* old_count, u32* new_start, u32* new_count) {
    // Format: @@ -old_start[,old_count] +new_start[,new_count] @@...
    if line.length < 7 || line[0] != '@' || line[1] != '@' || line[2] != ' ' || line[3] != '-' {
        return false;
    }

    index: s64 = 4;
    if !parse_unsigned_number(line, &index, old_start) {
        return false;
    }

    *old_count = 1;
    if index < line.length && line[index] == ',' {
        index++;
        if !parse_unsigned_number(line, &index, old_count) {
            return false;
        }
    }

    if index + 1 >= line.length || line[index] != ' ' || line[index + 1] != '+' {
        return false;
    }
    index += 2;

    if !parse_unsigned_number(line, &index, new_start) {
        return false;
    }

    *new_count = 1;
    if index < line.length && line[index] == ',' {
        index++;
        if !parse_unsigned_number(line, &index, new_count) {
            return false;
        }
    }

    return true;
}

bool diff_line_starts_with(Array<string> lines, s64 index, u8 prefix) {
    if index < 0 || index >= lines.length return false;
    line := lines[index];
    return line.length > 0 && line[0] == prefix;
}

bool is_binary_diff_output(string output) {
    return string_contains(output, "Binary files ", true) ||
           string_contains(output, "GIT binary patch", true) ||
           string_contains(output, "Cannot display: file marked as a binary type", true);
}

load_diff_view_job(int thread_index, JobData data) {
    request := cast(DiffRequest*, data.pointer);
    defer {
        free_allocation(request.relative_path.data);
        free_allocation(request.directory.data);
        free_allocation(request);
    }

    pending: PendingDiff = {
        request_id = request.request_id;
        source_buffer = request.source_buffer;
        source_line = request.source_line;
    }

    has_command, command := build_source_control_diff_command(request.workspace, request.relative_path, true);
    if !has_command {
        pending.error_message = "No source control configured for this workspace";
        publish_pending_diff(request.workspace, pending);
        return;
    }

    ran, _, diff_output := run_command_capture(command, request.directory);
    defer if diff_output.length > 0 free_allocation(diff_output.data);

    if !ran {
        pending.error_message = "Failed to run source control diff command";
        publish_pending_diff(request.workspace, pending);
        return;
    }

    if diff_output.length == 0 {
        pending.error_message = format_string("No changes in \"%\"", allocate, request.relative_path);
        pending.error_allocated = true;
        publish_pending_diff(request.workspace, pending);
        return;
    }

    if is_binary_diff_output(diff_output) {
        pending.error_message = "Cannot diff binary file";
        publish_pending_diff(request.workspace, pending);
        return;
    }

    full_path := temp_string(request.directory, "/", request.relative_path);
    file_found, file_content := read_file(full_path, allocate);
    defer if file_content.length > 0 free_allocation(file_content.data);

    if !file_found {
        pending.error_message = format_string("Unable to read file \"%\"", allocate, request.relative_path);
        pending.error_allocated = true;
        publish_pending_diff(request.workspace, pending);
        return;
    }

    current_lines := split_file_lines_allocated(file_content);
    defer if current_lines.length > 0 free_allocation(current_lines.data);

    diff_lines := split_file_lines_allocated(diff_output);
    defer if diff_lines.length > 0 free_allocation(diff_lines.data);

    left_buffer := create_empty_diff_buffer(request.syntax);
    right_buffer := create_empty_diff_buffer(request.syntax);
    row_builder: DiffRowBuilder;
    hunk_builder: DiffHunkBuilder;

    current_old_line: u32 = 1;
    current_new_line: u32 = 1;
    hunk_found := false;

    diff_index: s64 = 0;
    while diff_index < diff_lines.length {
        header_line := diff_lines[diff_index];
        old_start, old_count, new_start, new_count: u32;
        if !parse_hunk_header(header_line, &old_start, &old_count, &new_start, &new_count) {
            diff_index++;
            continue;
        }

        hunk_found = true;
        diff_index++;

        target_new_line := new_start;
        if new_count == 0 {
            target_new_line = new_start + 1;
        }
        if target_new_line < 1 {
            target_new_line = 1;
        }

        // Emit unchanged lines before this hunk
        while current_new_line < target_new_line && current_new_line <= cast(u32, current_lines.length) {
            text := current_lines[current_new_line - 1];
            append_line_to_diff_buffer(left_buffer, text);
            append_line_to_diff_buffer(right_buffer, text);
            context_row: DiffRow = {
                left_line_number = current_old_line;
                right_line_number = current_new_line;
                left_kind = DiffLineKind.Context;
                right_kind = DiffLineKind.Context;
            }
            append_diff_row(&row_builder, context_row);
            current_old_line++;
            current_new_line++;
        }

        old_remaining := old_count;
        new_remaining := new_count;

        while diff_index < diff_lines.length && (old_remaining > 0 || new_remaining > 0) {
            line := diff_lines[diff_index];
            if line.length == 0 {
                // Treat an empty line inside a hunk as a blank context line
                if old_remaining > 0 && new_remaining > 0 {
                    append_line_to_diff_buffer(left_buffer, empty_string);
                    append_line_to_diff_buffer(right_buffer, empty_string);
                    blank_row: DiffRow = {
                        left_line_number = current_old_line;
                        right_line_number = current_new_line;
                        left_kind = DiffLineKind.Context;
                        right_kind = DiffLineKind.Context;
                    }
                    append_diff_row(&row_builder, blank_row);
                    current_old_line++;
                    current_new_line++;
                    old_remaining--;
                    new_remaining--;
                    diff_index++;
                    continue;
                }
                break;
            }

            prefix := line[0];
            if prefix == '\\' {
                // "\ No newline at end of file"
                diff_index++;
                continue;
            }

            if prefix == ' ' {
                content: string = {
                    length = line.length - 1;
                    data = line.data + 1;
                }
                append_line_to_diff_buffer(left_buffer, content);
                append_line_to_diff_buffer(right_buffer, content);
                hunk_context_row: DiffRow = {
                    left_line_number = current_old_line;
                    right_line_number = current_new_line;
                    left_kind = DiffLineKind.Context;
                    right_kind = DiffLineKind.Context;
                }
                append_diff_row(&row_builder, hunk_context_row);
                current_old_line++;
                current_new_line++;
                if old_remaining > 0 old_remaining--;
                if new_remaining > 0 new_remaining--;
                diff_index++;
            }
            else if prefix == '-' || prefix == '+' {
                removed_start := diff_index;
                removed_count: u32 = 0;
                while old_remaining > 0 && diff_line_starts_with(diff_lines, diff_index, '-') {
                    removed_count++;
                    old_remaining--;
                    diff_index++;
                    if diff_line_starts_with(diff_lines, diff_index, '\\') {
                        diff_index++;
                    }
                }

                added_start := diff_index;
                added_count: u32 = 0;
                while new_remaining > 0 && diff_line_starts_with(diff_lines, diff_index, '+') {
                    added_count++;
                    new_remaining--;
                    diff_index++;
                    if diff_line_starts_with(diff_lines, diff_index, '\\') {
                        diff_index++;
                    }
                }

                pair_count := removed_count;
                if added_count > pair_count {
                    pair_count = added_count;
                }

                if pair_count > 0 {
                    block_start_row := row_builder.count;
                    block_old_start := current_old_line;
                    block_new_start := current_new_line;

                    removed_cursor := removed_start;
                    added_cursor := added_start;
                    each i in pair_count {
                        row: DiffRow;

                        if i < removed_count {
                            while diff_line_starts_with(diff_lines, removed_cursor, '\\') {
                                removed_cursor++;
                            }
                            removed_line := diff_lines[removed_cursor++];
                            removed_text: string = {
                                length = removed_line.length - 1;
                                data = removed_line.data + 1;
                            }
                            append_line_to_diff_buffer(left_buffer, removed_text);
                            row.left_line_number = current_old_line;
                            row.left_kind = DiffLineKind.Removed;
                            current_old_line++;
                        }
                        else {
                            append_line_to_diff_buffer(left_buffer, empty_string);
                            row.left_line_number = 0;
                            row.left_kind = DiffLineKind.Filler;
                        }

                        if i < added_count {
                            while diff_line_starts_with(diff_lines, added_cursor, '\\') {
                                added_cursor++;
                            }
                            added_line := diff_lines[added_cursor++];
                            added_text: string = {
                                length = added_line.length - 1;
                                data = added_line.data + 1;
                            }
                            append_line_to_diff_buffer(right_buffer, added_text);
                            row.right_line_number = current_new_line;
                            row.right_kind = DiffLineKind.Added;
                            current_new_line++;
                        }
                        else {
                            append_line_to_diff_buffer(right_buffer, empty_string);
                            row.right_line_number = 0;
                            row.right_kind = DiffLineKind.Filler;
                        }

                        append_diff_row(&row_builder, row);
                    }

                    new_hunk: DiffHunk = {
                        start_row = block_start_row;
                        end_row = row_builder.count - 1;
                        old_start = block_old_start;
                        new_start = block_new_start;
                    }
                    append_diff_hunk(&hunk_builder, new_hunk);
                }
            }
            else {
                break;
            }
        }
    }

    if !hunk_found || hunk_builder.count == 0 {
        free_buffer(left_buffer);
        free_buffer(right_buffer);
        if row_builder.capacity > 0 free_allocation(row_builder.rows.data);
        if hunk_builder.capacity > 0 free_allocation(hunk_builder.hunks.data);

        pending.error_message = format_string("No changes in \"%\"", allocate, request.relative_path);
        pending.error_allocated = true;
        publish_pending_diff(request.workspace, pending);
        return;
    }

    // Emit remaining unchanged lines after the final hunk
    while current_new_line <= cast(u32, current_lines.length) {
        text := current_lines[current_new_line - 1];
        append_line_to_diff_buffer(left_buffer, text);
        append_line_to_diff_buffer(right_buffer, text);
        trailing_row: DiffRow = {
            left_line_number = current_old_line;
            right_line_number = current_new_line;
            left_kind = DiffLineKind.Context;
            right_kind = DiffLineKind.Context;
        }
        append_diff_row(&row_builder, trailing_row);
        current_old_line++;
        current_new_line++;
    }

    left_total := current_old_line - 1;
    right_total := current_new_line - 1;
    if left_total == 0 left_total = 1;
    if right_total == 0 right_total = 1;

    left_buffer.line_count_digits = compute_line_digits(left_total);
    right_buffer.line_count_digits = compute_line_digits(right_total);

    row_builder.rows.length = cast(s64, row_builder.count);
    hunk_builder.hunks.length = cast(s64, hunk_builder.count);

    pending.has_changes = true;
    pending.relative_path = copy_string(request.relative_path);
    pending.left_buffer = left_buffer;
    pending.right_buffer = right_buffer;
    pending.rows = row_builder.rows;
    pending.hunks = hunk_builder.hunks;
    pending.left_line_count = current_old_line - 1;
    pending.right_line_count = current_new_line - 1;

    publish_pending_diff(request.workspace, pending);
}

publish_pending_diff(Workspace* workspace, PendingDiff pending) {
    semaphore_wait(&workspace.diff_data.mutex);
    if pending.request_id == workspace.diff_data.request_id {
        if workspace.diff_data.has_pending {
            free_pending_diff(&workspace.diff_data.pending);
        }
        workspace.diff_data.pending = pending;
        workspace.diff_data.has_pending = true;
        workspace.diff_data.loading = false;
    }
    else {
        free_pending_diff(&pending);
    }
    semaphore_release(&workspace.diff_data.mutex);

    trigger_window_update();
}

apply_pending_diff(Workspace* workspace) {
    pending: PendingDiff;
    has_pending := false;

    semaphore_wait(&workspace.diff_data.mutex);
    if workspace.diff_data.has_pending {
        pending = workspace.diff_data.pending;
        empty_pending: PendingDiff;
        workspace.diff_data.pending = empty_pending;
        workspace.diff_data.has_pending = false;
        has_pending = true;
    }
    semaphore_release(&workspace.diff_data.mutex);

    if !has_pending return;

    if pending.request_id != workspace.diff_data.request_id {
        free_pending_diff(&pending);
        return;
    }

    if !pending.has_changes {
        if !string_is_empty(pending.error_message) {
            set_command_result(pending.error_message, pending.error_allocated);
            pending.error_allocated = false;
        }
        free_pending_diff(&pending);
        return;
    }

    clear_active_diff_data(&workspace.diff_data);

    diff := &workspace.diff_data;
    diff.displayed = true;
    diff.selected_window = SelectedWindow.Right;
    diff.relative_path = pending.relative_path;
    diff.source_buffer = pending.source_buffer;
    diff.left_buffer = pending.left_buffer;
    diff.right_buffer = pending.right_buffer;
    diff.rows = pending.rows;
    diff.hunks = pending.hunks;
    diff.left_line_count = pending.left_line_count;
    diff.right_line_count = pending.right_line_count;

    empty_window: BufferWindow;
    diff.left_window = empty_window;
    diff.left_window.buffer = diff.left_buffer;
    diff.left_window.is_static_window = true;

    diff.right_window = empty_window;
    diff.right_window.buffer = diff.right_buffer;
    diff.right_window.is_static_window = true;

    initial_row := find_initial_diff_row(diff, pending.source_line);
    diff.right_window.line = initial_row;
    diff.left_window.line = initial_row;
    center_diff_window_on_row(workspace, initial_row);

    edit_mode = EditMode.Normal;
    reset_key_command();
    reset_post_movement_command();
}

free_pending_diff(PendingDiff* pending) {
    if pending.error_allocated && !string_is_empty(pending.error_message) {
        free_allocation(pending.error_message.data);
    }
    if !string_is_empty(pending.relative_path) {
        free_allocation(pending.relative_path.data);
    }
    if pending.left_buffer != null {
        free_buffer(pending.left_buffer);
    }
    if pending.right_buffer != null {
        free_buffer(pending.right_buffer);
    }
    if pending.rows.length > 0 {
        free_allocation(pending.rows.data);
    }
    if pending.hunks.length > 0 {
        free_allocation(pending.hunks.data);
    }

    empty_pending: PendingDiff;
    *pending = empty_pending;
}

clear_active_diff_data(DiffData* diff) {
    diff.displayed = false;
    diff.source_buffer = null;

    if !string_is_empty(diff.relative_path) {
        free_allocation(diff.relative_path.data);
        diff.relative_path = empty_string;
    }
    if diff.left_buffer != null {
        free_buffer(diff.left_buffer);
        diff.left_buffer = null;
    }
    if diff.right_buffer != null {
        free_buffer(diff.right_buffer);
        diff.right_buffer = null;
    }
    if diff.rows.length > 0 {
        free_allocation(diff.rows.data);
        diff.rows.data = null;
        diff.rows.length = 0;
    }
    if diff.hunks.length > 0 {
        free_allocation(diff.hunks.data);
        diff.hunks.data = null;
        diff.hunks.length = 0;
    }

    empty_window: BufferWindow;
    diff.left_window = empty_window;
    diff.right_window = empty_window;
    diff.left_line_count = 0;
    diff.right_line_count = 0;
}

sync_diff_windows(Workspace* workspace) {
    diff := &workspace.diff_data;
    if diff.selected_window == SelectedWindow.Left {
        diff.right_window.start_line = diff.left_window.start_line;
        diff.right_window.line = diff.left_window.line;
    }
    else {
        diff.left_window.start_line = diff.right_window.start_line;
        diff.left_window.line = diff.right_window.line;
    }
}

int compare_diff_hunk_contains_row(DiffHunk hunk, DiffHunk target) {
    if hunk.end_row < target.start_row return -1;
    if hunk.start_row > target.start_row return 1;
    return 0;
}

u32 find_initial_diff_row(DiffData* diff, u32 source_line) {
    if diff.hunks.length == 0 return 0;

    // Pick the first hunk at or after the user's current source line; fallback to the first hunk
    low: s64 = 0;
    high: s64 = diff.hunks.length;
    while low < high {
        middle := low + (high - low) / 2;
        if diff.hunks[middle].new_start < source_line {
            low = middle + 1;
        }
        else {
            high = middle;
        }
    }

    if low < diff.hunks.length {
        return diff.hunks[low].start_row;
    }

    return diff.hunks[0].start_row;
}

u32 find_current_hunk_index(DiffData* diff, u32 cursor_row) {
    if diff.hunks.length == 0 return 0;

    target: DiffHunk = { start_row = cursor_row; }
    index := binary_search(diff.hunks, target, compare_diff_hunk_contains_row);
    if index >= 0 {
        return cast(u32, index + 1);
    }

    return 0;
}

center_diff_window_on_row(Workspace* workspace, u32 target_row) {
    diff := &workspace.diff_data;
    max_lines := global_font_config.max_lines_without_bottom_window;
    half := max_lines / 2;
    start_row: u32 = 0;
    if target_row > half {
        start_row = target_row - half;
    }

    diff.left_window.line = target_row;
    diff.left_window.start_line = start_row;
    diff.left_window.cursor = 0;

    diff.right_window.line = target_row;
    diff.right_window.start_line = start_row;
    diff.right_window.cursor = 0;
}

jump_to_diff_source_line(Workspace* workspace) {
    diff := &workspace.diff_data;
    if !diff.displayed || diff.rows.length == 0 return;

    active_window := get_active_diff_window(workspace);
    row_index := clamp(active_window.line, 0, cast(u32, diff.rows.length - 1));

    target_line := diff.rows[row_index].right_line_number;
    if target_line == 0 {
        // Search forward then backward for the nearest non-filler right-side line
        forward := row_index + 1;
        while forward < cast(u32, diff.rows.length) {
            if diff.rows[forward].right_line_number > 0 {
                target_line = diff.rows[forward].right_line_number;
                break;
            }
            forward++;
        }

        if target_line == 0 && row_index > 0 {
            backward := row_index - 1;
            while true {
                if diff.rows[backward].right_line_number > 0 {
                    target_line = diff.rows[backward].right_line_number;
                    break;
                }
                if backward == 0 break;
                backward--;
            }
        }
    }

    source_buffer := diff.source_buffer;
    close_diff_view(workspace);

    if source_buffer != null && !source_buffer.closed {
        buffer_window := open_buffer_window(workspace, source_buffer);
        if buffer_window != null && target_line > 0 {
            buffer_window.line = clamp(target_line - 1, 0, source_buffer.line_count - 1);
            buffer_window.cursor = 0;
            adjust_start_line(buffer_window);
        }
    }
}

u32 diff_rendered_line_count(u32 max_chars, u32 char_count) {
    if char_count == 0 || max_chars == 0 return 1;
    lines := char_count / max_chars;
    if char_count % max_chars lines++;
    return lines;
}

int compute_diff_cursor(BufferLine* line, u32 window_cursor) {
    if line.length == 0 {
        return 0;
    }

    cursor := cast(int, window_cursor);
    if cursor >= cast(int, line.length) {
        cursor = cast(int, line.length - 1);
    }
    return cursor;
}

int, int compute_diff_visual_range(BufferLine* line, u32 row_index, int visual_start_row, int visual_end_row, int cursor, u32 window_cursor) {
    if line.length == 0 {
        return -1, -1;
    }

    visual_start := 0;
    visual_end := cast(int, line.length - 1);
    switch edit_mode {
        case EditMode.Visual; {
            if visual_start_row == visual_end_row {
                if cursor > cast(int, visual_mode_data.cursor) {
                    visual_start = cast(int, visual_mode_data.cursor);
                    visual_end = cursor;
                }
                else {
                    visual_start = cursor;
                    visual_end = cast(int, visual_mode_data.cursor);
                }
            }
            else if cast(int, row_index) == visual_start_row {
                if cursor == -1 {
                    visual_start = cast(int, visual_mode_data.cursor);
                }
                else {
                    visual_start = cursor;
                }
            }
            else if cast(int, row_index) == visual_end_row {
                if cursor == -1 {
                    visual_end = cast(int, visual_mode_data.cursor);
                }
                else {
                    visual_end = cursor;
                }
            }
        }
        case EditMode.VisualBlock; {
            if window_cursor > visual_mode_data.cursor {
                visual_start = cast(int, visual_mode_data.cursor);
                visual_end = cast(int, window_cursor);
            }
            else {
                visual_start = cast(int, window_cursor);
                visual_end = cast(int, visual_mode_data.cursor);
            }
        }
    }

    return visual_start, visual_end;
}

draw_diff_status_bar(float x, float max_x, float y, bool selected, string relative_path, string side_label, u32 line_number, u32 total_lines, u32 column, u32 current_hunk, u32 total_hunks) {
    highlight_color: Vector4;
    if selected {
        mode_string := " DIFF ";
        highlight_color = appearance.normal_mode_color;
        switch edit_mode {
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

        render_text(mode_string, settings.font_size, x, y, appearance.font_color, highlight_color);
        x += mode_string.length * global_font_config.quad_advance;
    }

    render_text(settings.font_size, x + global_font_config.quad_advance, y, appearance.font_color, vec4(), "% %", relative_path, side_label);

    if total_hunks > 0 {
        if current_hunk > 0 {
            render_text(settings.font_size, max_x, y, appearance.font_color, highlight_color, " Hunk %/%  %/% % ", TextAlignment.Right, current_hunk, total_hunks, line_number, total_lines, column + 1);
        }
        else {
            render_text(settings.font_size, max_x, y, appearance.font_color, highlight_color, " % hunks  %/% % ", TextAlignment.Right, total_hunks, line_number, total_lines, column + 1);
        }
    }
    else {
        render_text(settings.font_size, max_x, y, appearance.font_color, highlight_color, " %/% % ", TextAlignment.Right, line_number, total_lines, column + 1);
    }
}
