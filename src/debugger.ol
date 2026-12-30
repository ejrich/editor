struct DebuggerData {
    running: bool;
    started: bool;
    failed_to_start: bool;
    exited: bool;
    exit_code: int;
    process: ProcessData;
    buffer: Buffer = { read_only = true; title = get_debugger_buffer_title; }
    buffer_window: BufferWindow;
    send_mutex: Semaphore;
    data_mutex: Semaphore;
    command_executing: bool;
    command_exited: bool;
    skip_next_stop: bool;
    wait_for_full_output: bool;
    parse_status: DebuggerParseStatus;
    paused_buffer: Buffer*;
    paused_line: u32;
    view: DebuggerView;
    views_focused: bool;
    view_start_index: u16;
    view_index: u16;
    local_variables: DynamicArray<LocalVariable>;
    local_variables_data: string;
    watches: DynamicArray<WatchExpression>;
    evaluating_watch: bool;
    watch_index: u16;
    parsing_type: bool;
    parsing_value: bool;
    set_is_struct: bool;
    target_debug_value: DebugValue**;
    editing_watch: bool;
    editing_variable: bool;
    set_variable_error: bool;
    editing_index: u16;
    stack_frames: DynamicArray<StackFrame>;
    max_function_length: int;
    max_location_length: int;
    stack_frames_data: string;
    threads: DynamicArray<Thread>;
    registers: DynamicArray<Register>;
}

enum DebuggerView : u8 {
    Locals;
    Watches;
    Stack;
    Threads;
    Registers;
}

enum DebuggerParseStatus : u8 {
    None;
    Source;
    StackTrace;
    Registers;
    Threads;
    Variables;
    Expression;
    SetValue;
}

struct Breakpoint {
    line: u32;
    active: bool;
    next: Breakpoint*;
}

struct LocalVariable {
    name: string;
    type: string;
    value: DebugValue;
}

struct StackFrame {
    active: bool;
    index: u16;
    address: u64;
    function: string;
    location: string;
}

struct Register {
    name: string;
    size: u8;
    value: u64;
}

struct Thread {
    number: int;
    id: int;
    active: bool;
}

struct WatchExpression {
    expression: string;
    error: bool;
    parsing: bool;
    type: string;
    data: string;
    value: DebugValue;
    value_data: string;
}

struct DebugValue {
    error: bool;
    is_pointer: bool;
    is_struct: bool;
    expanded: bool;
    value: string;
    struct_field_values: Array<StructFieldDebugValue>;
    pointer_value: DebugValue*;

    // For memory management
    data: string;
}

struct StructFieldDebugValue {
    name: string;
    value: DebugValue;
}

struct DynamicArray<T> {
    length: u64;
    array: Array<T>;
}

draw_debugger_views(Workspace* workspace) {
    if !workspace.debugger_data.running return;

    divider_quad: QuadInstanceData = {
        color = appearance.font_color;
        position = { y = global_font_config.bottom_window_divider_y; }
        flags = QuadFlags.Solid;
        width = 2.0 / settings.window_width;
        height = global_font_config.bottom_window_divider_height;
    }

    draw_quad(&divider_quad, 1);

    x := global_font_config.quad_advance;
    y := 1.0 - global_font_config.first_line_offset - global_font_config.line_height * (global_font_config.max_lines_with_bottom_window + 1);

    views := cast(EnumTypeInfo*, type_of(DebuggerView));
    each view in views.values {
        color := appearance.font_color;
        background: Vector4;
        if view.value == cast(u8, workspace.debugger_data.view) {
            color = appearance.visual_font_color;
            background = appearance.font_color;
        }

        render_text(view.name, settings.font_size, x, y, color, background);
        x += (view.name.length + 1) * global_font_config.quad_advance;
    }

    draw_list_line(y);

    x = 0.0;
    y -= global_font_config.line_height;

    available_lines := global_font_config.bottom_window_max_lines;
    i := workspace.debugger_data.view_start_index;
    blank_background: Vector4;

    semaphore_wait(&workspace.debugger_data.data_mutex);
    defer semaphore_release(&workspace.debugger_data.data_mutex);

    switch workspace.debugger_data.view {
        case DebuggerView.Locals; {
            if !workspace.debugger_data.command_executing {
                variable_index, line_index: u32;
                while available_lines > 0 && variable_index < workspace.debugger_data.local_variables.length {
                    if workspace.debugger_data.views_focused && i == workspace.debugger_data.view_index {
                        draw_selected_line(y, workspace.debugger_data.editing_variable);
                    }

                    local := &workspace.debugger_data.local_variables.array[variable_index];

                    if workspace.debugger_data.editing_variable && workspace.debugger_data.views_focused && variable_index == workspace.debugger_data.editing_index {
                        value_string: string = {
                            length = edit_length;
                            data = edit_buffer.data;
                        }

                        render_highlighted_line_with_cursor(value_string, x, y, edit_cursor, 1.0);
                    }
                    else {
                        if line_index < i {
                            x, y, line_index, available_lines, i = draw_debug_value(workspace, &local.value, x, y, line_index, available_lines, i);
                        }
                        else {
                            render_text(local.name, settings.font_size, x, y, appearance.font_color, blank_background);

                            x += (local.name.length + 1) * global_font_config.quad_advance;
                            render_text("(", settings.font_size, x, y, appearance.font_color, blank_background);

                            x += global_font_config.quad_advance;
                            render_text(local.type, settings.font_size, x, y, appearance.font_color, blank_background);

                            x += local.type.length * global_font_config.quad_advance;
                            render_text(") =", settings.font_size, x, y, appearance.font_color, blank_background);

                            x += 4 * global_font_config.quad_advance;
                            x, y, line_index, available_lines, i = draw_debug_value(workspace, &local.value, x, y, line_index, available_lines, i);
                        }
                    }

                    if line_index >= i && available_lines > 0 {
                        i++;
                        draw_list_line(y);
                        available_lines--;
                        y -= global_font_config.line_height;
                    }
                    line_index++;
                    variable_index++;
                    x = 0.0;
                }
            }
        }
        case DebuggerView.Watches; {
            watch_index, line_index: u32;
            while available_lines > 0 && watch_index < workspace.debugger_data.watches.length {
                if workspace.debugger_data.views_focused && i == workspace.debugger_data.view_index {
                    draw_selected_line(y, workspace.debugger_data.editing_watch);
                }

                if workspace.debugger_data.editing_watch && workspace.debugger_data.views_focused && watch_index == workspace.debugger_data.editing_index {
                    watch_string: string = {
                        length = edit_length;
                        data = edit_buffer.data;
                    }

                    render_highlighted_line_with_cursor(watch_string, x, y, edit_cursor, 1.0);
                    watch_index++;
                }
                else {
                    watch := &workspace.debugger_data.watches.array[watch_index++];

                    if line_index < i {
                        x, y, line_index, available_lines, i = draw_debug_value(workspace, &watch.value, x, y, line_index, available_lines, i);
                    }
                    else {
                        render_text(watch.expression, settings.font_size, x, y, appearance.font_color, blank_background);

                        if !workspace.debugger_data.command_executing {
                            x += (watch.expression.length + 1) * global_font_config.quad_advance;

                            if watch.error {
                                render_text("= ??", settings.font_size, x, y, appearance.font_color, blank_background);
                            }
                            else if !watch.parsing {
                                render_text("(", settings.font_size, x, y, appearance.font_color, blank_background);

                                x += global_font_config.quad_advance;
                                render_text(watch.type, settings.font_size, x, y, appearance.font_color, blank_background);

                                x += watch.type.length * global_font_config.quad_advance;
                                render_text(") =", settings.font_size, x, y, appearance.font_color, blank_background);

                                x += 4 * global_font_config.quad_advance;
                                x, y, line_index, available_lines, i = draw_debug_value(workspace, &watch.value, x, y, line_index, available_lines, i);
                            }
                        }
                    }
                }

                if line_index >= i && available_lines > 0 {
                    i++;
                    draw_list_line(y);
                    available_lines--;
                    y -= global_font_config.line_height;
                }
                line_index++;
                x = 0.0;
            }

            if workspace.debugger_data.views_focused && i == workspace.debugger_data.view_index {
                draw_selected_line(y, workspace.debugger_data.editing_watch);
                if workspace.debugger_data.editing_watch {
                    watch_string: string = {
                        length = edit_length;
                        data = edit_buffer.data;
                    }

                    render_highlighted_line_with_cursor(watch_string, x, y, edit_cursor, 1.0);
                }
            }
        }
        case DebuggerView.Stack; {
            if !workspace.debugger_data.command_executing {
                header_start := "  #   "; #const
                render_text(header_start, settings.font_size, x, y, appearance.font_color, blank_background);

                x += header_start.length * global_font_config.quad_advance;
                render_text("Function", settings.font_size, x, y, appearance.font_color, blank_background);

                x += workspace.debugger_data.max_function_length * global_font_config.quad_advance;
                render_text("Location", settings.font_size, x, y, appearance.font_color, blank_background);

                x += workspace.debugger_data.max_location_length * global_font_config.quad_advance;
                render_text("Address", settings.font_size, x, y, appearance.font_color, blank_background);
                draw_list_line(y);
                available_lines--;

                while available_lines > 0 && i < workspace.debugger_data.stack_frames.length {
                    x = 0.0;
                    y -= global_font_config.line_height;

                    if workspace.debugger_data.views_focused && i == workspace.debugger_data.view_index {
                        draw_selected_line(y);
                    }

                    frame := workspace.debugger_data.stack_frames.array[i++];
                    if frame.active {
                        draw_cursor(x, y, appearance.syntax_colors[cast(u8, SyntaxColor.Red)]);
                    }

                    x += 2 * global_font_config.quad_advance;
                    render_text(settings.font_size, x, y, appearance.font_color, blank_background, "%", frame.index);

                    x += 4 * global_font_config.quad_advance;
                    render_text(frame.function, settings.font_size, x, y, appearance.font_color, blank_background);

                    x += workspace.debugger_data.max_function_length * global_font_config.quad_advance;
                    render_text(frame.location, settings.font_size, x, y, appearance.font_color, blank_background);

                    x += workspace.debugger_data.max_location_length * global_font_config.quad_advance;
                    render_text(settings.font_size, x, y, appearance.font_color, blank_background, "0x%", uint_format(frame.address, 16, 16));

                    available_lines--;
                }
            }
        }
        case DebuggerView.Threads; {
            if !workspace.debugger_data.command_executing {
                render_text("  #     Id", settings.font_size, x, y, appearance.font_color, blank_background);
                draw_list_line(y);
                available_lines--;

                while available_lines > 0 && i < workspace.debugger_data.threads.length {
                    x = 0.0;
                    y -= global_font_config.line_height;

                    if workspace.debugger_data.views_focused && i == workspace.debugger_data.view_index {
                        draw_selected_line(y);
                    }

                    thread := workspace.debugger_data.threads.array[i++];
                    if thread.active {
                        draw_cursor(x, y, appearance.syntax_colors[cast(u8, SyntaxColor.Red)]);
                    }

                    x += 2 * global_font_config.quad_advance;
                    render_text(settings.font_size, x, y, appearance.font_color, blank_background, "%", thread.number);

                    x += 6 * global_font_config.quad_advance;
                    render_text(settings.font_size, x, y, appearance.font_color, blank_background, "%", thread.id);

                    available_lines--;
                }
            }
        }
        case DebuggerView.Registers; {
            if !workspace.debugger_data.command_executing {
                render_text("Name      Value", settings.font_size, x, y, appearance.font_color, blank_background);
                draw_list_line(y);
                available_lines--;

                while available_lines > 0 && i < workspace.debugger_data.registers.length {
                    x = 0.0;
                    y -= global_font_config.line_height;

                    if workspace.debugger_data.views_focused && i == workspace.debugger_data.view_index {
                        draw_selected_line(y);
                    }

                    register := workspace.debugger_data.registers.array[i++];
                    render_text(register.name, settings.font_size, x, y, appearance.font_color, blank_background);

                    x += 10 * global_font_config.quad_advance;
                    render_text(settings.font_size, x, y, appearance.font_color, blank_background, "0x%", uint_format(register.value, 16, register.size / 4));

                    available_lines--;
                }
            }
        }
    }
}

bool handle_debugger_press(PressState state, KeyCode code, ModCode mod, string char) {
    workspace := get_workspace();

    if !workspace.debugger_data.running || !workspace.bottom_window_selected || !workspace.debugger_data.views_focused {
        return false;
    }

    if workspace.debugger_data.view != DebuggerView.Watches && workspace.debugger_data.view != DebuggerView.Locals {
        return false;
    }

    switch code {
        case KeyCode.Enter; {
            if workspace.debugger_data.editing_watch {
                expression := get_edit_string();

                if workspace.debugger_data.editing_index < workspace.debugger_data.watches.length {
                    if expression.length {
                        changed: bool;
                        semaphore_wait(&workspace.debugger_data.data_mutex);
                        if workspace.debugger_data.editing_index < workspace.debugger_data.watches.length {
                            watch := &workspace.debugger_data.watches.array[workspace.debugger_data.editing_index];
                            if watch.expression != expression {
                                clear_watch(watch);
                                allocate_strings(&expression);
                                watch.expression = expression;
                                changed = true;
                            }
                        }
                        semaphore_release(&workspace.debugger_data.data_mutex);
                        if changed trigger_load_watches(workspace);
                    }
                    else {
                        delete_watch(workspace, workspace.debugger_data.editing_index);
                    }
                }
                else if expression.length {
                    allocate_strings(&expression);
                    watch: WatchExpression = {
                        expression = expression;
                    }

                    semaphore_wait(&workspace.debugger_data.data_mutex);
                    add_to_array(&workspace.debugger_data.watches, watch);
                    semaphore_release(&workspace.debugger_data.data_mutex);
                    trigger_load_watches(workspace);
                }

                workspace.debugger_data.editing_watch = false;
            }
            else if workspace.debugger_data.editing_variable {
                value := get_edit_string();

                if value.length {
                    variable_name: string;
                    semaphore_wait(&workspace.debugger_data.data_mutex);
                    if workspace.debugger_data.editing_index < workspace.debugger_data.local_variables.length {
                        variable_name = copy_string(workspace.debugger_data.local_variables.array[workspace.debugger_data.editing_index].name);
                    }
                    semaphore_release(&workspace.debugger_data.data_mutex);

                    if variable_name.length {
                        defer free_allocation(variable_name.data);

                        command := temp_string("expr ", variable_name, " = ", value, "\n");
                        workspace.debugger_data.parse_status = DebuggerParseStatus.SetValue;
                        workspace.debugger_data.wait_for_full_output = true;
                        send_command_to_debugger(workspace, command);

                        if !wait_for_debugger_parse(workspace) {
                            workspace.debugger_data.set_variable_error = false;
                        }
                        else if workspace.debugger_data.set_variable_error {
                            workspace.debugger_data.set_variable_error = false;
                        }
                        else {
                            workspace.debugger_data.parse_status = DebuggerParseStatus.Variables;
                            workspace.debugger_data.wait_for_full_output = true;
                            send_command_to_debugger(workspace, "frame variable -A -D 1000\n");
                        }
                    }
                }

                workspace.debugger_data.editing_variable = false;
            }
            else {
                edit_cursor = 0;
                edit_length = 0;

                semaphore_wait(&workspace.debugger_data.data_mutex);
                line_index := 0;
                if workspace.debugger_data.view == DebuggerView.Locals {
                    each i in workspace.debugger_data.local_variables.length {
                        variable := &workspace.debugger_data.local_variables.array[i];
                        if line_index == workspace.debugger_data.view_index {
                            workspace.debugger_data.editing_variable = true;
                            workspace.debugger_data.editing_index = i;
                            break;
                        }

                        line_index += get_debug_value_lines(&variable.value);
                    }
                }
                else if workspace.debugger_data.view == DebuggerView.Watches {
                    add_watch := true;
                    each i in workspace.debugger_data.watches.length {
                        watch := &workspace.debugger_data.watches.array[i];
                        if line_index == workspace.debugger_data.view_index {
                            copy_length := clamp(watch.expression.length, 0, edit_buffer_length);
                            memory_copy(edit_buffer.data, watch.expression.data, copy_length);

                            edit_cursor = copy_length;
                            edit_length = copy_length;
                            workspace.debugger_data.editing_watch = true;
                            add_watch = false;
                            workspace.debugger_data.editing_index = i;
                            break;
                        }
                        else if line_index > workspace.debugger_data.view_index {
                            add_watch = false;
                            break;
                        }

                        line_index += get_debug_value_lines(&watch.value);
                    }

                    if add_watch {
                        workspace.debugger_data.editing_index = workspace.debugger_data.watches.length;
                        workspace.debugger_data.editing_watch = true;
                    }
                }
                semaphore_release(&workspace.debugger_data.data_mutex);
            }

            return true;
        }
        case KeyCode.Escape; {
            workspace.debugger_data = {
                editing_watch = false;
                editing_variable = false;
            }
            return true;
        }
        case KeyCode.Backspace; {
            if workspace.debugger_data.editing_watch || workspace.debugger_data.editing_variable {
                if edit_length > 0 && edit_cursor > 0 {
                    edit_string: string = { length = edit_length; data = edit_buffer.data; }
                    new_cursor := utf8_prev_char(edit_string, cast(u32, edit_cursor));
                    delete_length := edit_cursor - new_cursor;
                    if edit_cursor < edit_length {
                        memory_copy(edit_buffer.data + new_cursor, edit_buffer.data + edit_cursor, edit_length - edit_cursor);
                    }

                    edit_cursor = new_cursor;
                    edit_length -= delete_length;
                }
            }
            else if workspace.debugger_data.view == DebuggerView.Watches {
                delete_watch_at_current_index(workspace);
            }

            return true;
        }
        case KeyCode.Delete; {
            if workspace.debugger_data.editing_watch || workspace.debugger_data.editing_variable {
                if edit_cursor < edit_length {
                    edit_string: string = { length = edit_length; data = edit_buffer.data; }
                    next_cursor := utf8_next_char(edit_string, cast(u32, edit_cursor));
                    delete_length := next_cursor - edit_cursor;
                    if next_cursor < edit_length {
                        memory_copy(edit_buffer.data + edit_cursor, edit_buffer.data + next_cursor, edit_length - next_cursor);
                    }

                    edit_length -= delete_length;
                }
            }
            else if workspace.debugger_data.view == DebuggerView.Watches {
                delete_watch_at_current_index(workspace);
            }

            return true;
        }
        case KeyCode.Left; {
            if workspace.debugger_data.editing_watch || workspace.debugger_data.editing_variable {
                edit_string: string = { length = edit_length; data = edit_buffer.data; }
                edit_cursor = utf8_prev_char(edit_string, cast(u32, edit_cursor));
                return true;
            }
            else if !workspace.debugger_data.command_executing {
                line_index := 0;
                current_line := workspace.debugger_data.view_index;
                finished := false;

                switch workspace.debugger_data.view {
                    case DebuggerView.Locals; {
                        each i in workspace.debugger_data.local_variables.length {
                            local := &workspace.debugger_data.local_variables.array[i];
                            line_index, finished = toggle_debug_value(workspace, &local.value, line_index, current_line, false, empty_string);

                            if finished break;
                        }

                        return true;
                    }
                    case DebuggerView.Watches; {
                        each i in workspace.debugger_data.watches.length {
                            watch := &workspace.debugger_data.watches.array[i];
                            line_index, finished = toggle_debug_value(workspace, &watch.value, line_index, current_line, false, empty_string);

                            if finished break;
                        }

                        return true;
                    }
                }
            }
        }
        case KeyCode.Right; {
            if workspace.debugger_data.editing_watch || workspace.debugger_data.editing_variable {
                edit_string: string = { length = edit_length; data = edit_buffer.data; }
                edit_cursor = utf8_next_char(edit_string, cast(u32, edit_cursor));
                return true;
            }
            else if !workspace.debugger_data.command_executing {
                line_index := 0;
                current_line := workspace.debugger_data.view_index;
                finished := false;

                switch workspace.debugger_data.view {
                    case DebuggerView.Locals; {
                        each i in workspace.debugger_data.local_variables.length {
                            local := &workspace.debugger_data.local_variables.array[i];
                            line_index, finished = toggle_debug_value(workspace, &local.value, line_index, current_line, true, local.name);

                            if finished break;
                        }

                        return true;
                    }
                    case DebuggerView.Watches; {
                        each i in workspace.debugger_data.watches.length {
                            watch := &workspace.debugger_data.watches.array[i];
                            line_index, finished = toggle_debug_value(workspace, &watch.value, line_index, current_line, true, watch.expression);

                            if finished break;
                        }

                        return true;
                    }
                }
            }
        }
        default; {
            if char.length > 0 && (mod & ModCode.Control) != ModCode.Control && (workspace.debugger_data.editing_watch || workspace.debugger_data.editing_variable) {
                if edit_length + char.length <= edit_buffer_length {
                    if edit_cursor < edit_length {
                        each i in edit_length - edit_cursor {
                            index := edit_length - i - 1;
                            edit_buffer[index + char.length] = edit_buffer[index];
                        }
                    }

                    memory_copy(edit_buffer.data + edit_cursor, char.data, char.length);

                    edit_cursor += char.length;
                    edit_length += char.length;
                }

                return true;
            }
        }
    }

    return false;
}

bool change_debugger_tab(int change) {
    workspace := get_workspace();

    if !workspace.debugger_data.running || !workspace.bottom_window_selected || !workspace.debugger_data.views_focused {
        return false;
    }

    view_type := cast(EnumTypeInfo*, type_of(DebuggerView));
    last_view := view_type.values[view_type.values.length - 1].value;

    view := cast(s8, workspace.debugger_data.view);
    view += change;

    if view < 0 {
        view = last_view;
    }
    else if view > last_view {
        view = 0;
    }

    workspace.debugger_data = {
        view = cast(DebuggerView, view);
        view_start_index = 0;
        view_index = 0;
    }

    return true;
}

bool change_debugger_index(int change) {
    workspace := get_workspace();

    if !workspace.debugger_data.running || !workspace.bottom_window_selected || !workspace.debugger_data.views_focused || (workspace.debugger_data.command_executing && workspace.debugger_data.view != DebuggerView.Watches) || workspace.debugger_data.editing_watch {
        return false;
    }

    adjust_view_index(workspace, change);

    return true;
}

BufferWindow* get_debugger_window(Workspace* workspace) {
    if workspace.debugger_data.running {
        return &workspace.debugger_data.buffer_window;
    }

    return null;
}

start_or_continue_debugger() {
    workspace := get_workspace();
    if workspace.debugger_data.running {
        if workspace.debugger_data.command_exited {
            start_debugger_command(workspace);
        }
        else {
            continue_debugger(workspace);
        }
    }
    else if !string_is_empty(workspace.local_settings.debug_command) {
        force_command_to_stop();
        workspace.debugger_data = {
            running = true;
            failed_to_start = false;
            exited = false;
            view = DebuggerView.Locals;
            view_start_index = 0;
            view_index = 0;
            skip_next_stop = false;
            local_variables = { length = 0; }
            stack_frames = { length = 0; }
            threads = { length = 0; }
        }

        create_thread(debugger_thread, workspace);
    }
}

bool stop_debugger() {
    workspace := get_workspace();
    if !workspace.debugger_data.running {
        return false;
    }

    data: JobData;
    data.pointer = workspace;
    queue_work(exit_debugger, data);
    return true;
}

free_breakpoints(Breakpoint* breakpoint) {
    while breakpoint {
        next := breakpoint.next;
        free_allocation(breakpoint);
        breakpoint = next;
    }
}

clear_and_free_buffer_breakpoints(Workspace* workspace, Buffer* buffer, Breakpoint* breakpoints) {
    if breakpoints == null return;

    if workspace != null && workspace.debugger_data.running && buffer != null {
        was_executing := workspace.debugger_data.command_executing;
        if was_executing {
            escape_debugger(workspace);
        }

        path_end := 0;
        each i in buffer.relative_path.length {
            if buffer.relative_path[i] == '/' {
                path_end = i + 1;
            }
        }

        file: string = { length = buffer.relative_path.length - path_end; data = buffer.relative_path.data + path_end; }

        breakpoint := breakpoints;
        while breakpoint {
            command := format_string("br clear -f % -l %\n", temp_allocate, file, breakpoint.line);
            send_command_to_debugger(workspace, command);
            breakpoint = breakpoint.next;
        }

        if was_executing {
            continue_debugger(workspace);
        }
    }

    free_breakpoints(breakpoints);
}

toggle_breakpoint() {
    workspace := get_workspace();
    if workspace.bottom_window_selected return;

    buffer_window, buffer := get_current_window_and_buffer();
    if buffer_window == null || buffer == null return;

    line := clamp(buffer_window.line, 0, buffer.line_count - 1) + 1;

    breakpoint := buffer.breakpoints;
    clear := false;
    while breakpoint {
        if breakpoint.line == line {
            clear = true;
            break;
        }

        breakpoint = breakpoint.next;
    }

    if workspace.debugger_data.running {
        was_executing := workspace.debugger_data.command_executing;
        if was_executing {
            escape_debugger(workspace);
        }

        command: string;
        if clear {
            path_end := 0;
            each i in buffer.relative_path.length {
                if buffer.relative_path[i] == '/' {
                    path_end = i + 1;
                }
            }

            file: string = { length = buffer.relative_path.length - path_end; data = buffer.relative_path.data + path_end; }
            command = format_string("br clear -f % -l %\n", temp_allocate, file, line);
        }
        else {
            command = format_string("b %:%\n", temp_allocate, buffer.relative_path, line);
        }

        send_command_to_debugger(workspace, command);

        if was_executing {
            continue_debugger(workspace);
        }
    }

    if clear {
        current_breakpoint := buffer.breakpoints;
        if current_breakpoint == breakpoint {
            buffer.breakpoints = breakpoint.next;
        }
        else {
            while current_breakpoint {
                if current_breakpoint.next == breakpoint {
                    current_breakpoint.next = breakpoint.next;
                    break;
                }

                current_breakpoint = current_breakpoint.next;
            }
        }

        free_allocation(breakpoint);
    }
    else {
        breakpoint = new<Breakpoint>();
        breakpoint.line = line;
        breakpoint.active = true;

        current_breakpoint := buffer.breakpoints;
        if current_breakpoint == null || line < current_breakpoint.line {
            breakpoint.next = current_breakpoint;
            buffer.breakpoints = breakpoint;
        }
        else {
            while current_breakpoint {
                if current_breakpoint.next == null || line < current_breakpoint.next.line {
                    breakpoint.next = current_breakpoint.next;
                    current_breakpoint.next = breakpoint;
                    break;
                }

                current_breakpoint = current_breakpoint.next;
            }
        }
    }
}

step_over() {
    workspace := get_workspace();
    if !workspace.debugger_data.running || workspace.debugger_data.command_executing || workspace.debugger_data.parse_status != DebuggerParseStatus.None return;

    send_command_to_debugger(workspace, "n\n");
    workspace.debugger_data.command_executing = true;
}

step_in() {
    workspace := get_workspace();
    if !workspace.debugger_data.running || workspace.debugger_data.command_executing || workspace.debugger_data.parse_status != DebuggerParseStatus.None return;

    send_command_to_debugger(workspace, "s\n");
    workspace.debugger_data.command_executing = true;
}

step_out() {
    workspace := get_workspace();
    if !workspace.debugger_data.running || workspace.debugger_data.command_executing || workspace.debugger_data.parse_status != DebuggerParseStatus.None return;

    send_command_to_debugger(workspace, "finish\n");
    workspace.debugger_data.command_executing = true;
}

run_to() {
    workspace := get_workspace();
    if workspace.bottom_window_selected || !workspace.debugger_data.running || workspace.debugger_data.command_executing return;

    buffer_window, buffer := get_current_window_and_buffer();
    if buffer_window == null || buffer == null return;

    line := clamp(buffer_window.line, 0, buffer.line_count - 1) + 1;

    command := format_string("br set -o 1 -f % -l %\n", temp_allocate, buffer.relative_path, line);
    send_command_to_debugger(workspace, command);
    continue_debugger(workspace);
}

skip_to() {
    workspace := get_workspace();
    if workspace.bottom_window_selected || !workspace.debugger_data.running || workspace.debugger_data.command_executing return;

    buffer_window, buffer := get_current_window_and_buffer();
    if buffer_window == null || buffer == null || buffer != workspace.debugger_data.paused_buffer return;

    line := clamp(buffer_window.line, 0, buffer.line_count - 1) + 1;

    command := format_string("jump %\n", temp_allocate, line);
    send_command_to_debugger(workspace, command);
    workspace.debugger_data.paused_line = line;
}

#private

adjust_view_index(Workspace* workspace, int change = 0) {
    semaphore_wait(&workspace.debugger_data.data_mutex);
    defer semaphore_release(&workspace.debugger_data.data_mutex);

    available_lines := global_font_config.bottom_window_max_lines;

    new_index := workspace.debugger_data.view_index + change;
    if new_index <= 0 {
        workspace.debugger_data = {
            view_start_index = 0;
            view_index = 0;
        }
    }
    else {
        max := 0;
        switch workspace.debugger_data.view {
            case DebuggerView.Locals; {
                if workspace.debugger_data.local_variables.length {
                    each i in workspace.debugger_data.local_variables.length {
                        local := &workspace.debugger_data.local_variables.array[i];
                        max += get_debug_value_lines(&local.value);
                    }
                    max--;
                }
            }
            case DebuggerView.Watches; {
                each i in workspace.debugger_data.watches.length {
                    watch := &workspace.debugger_data.watches.array[i];
                    max += get_debug_value_lines(&watch.value);
                }
            }
            case DebuggerView.Stack; {
                available_lines--;
                max = workspace.debugger_data.stack_frames.length - 1;
            }
            case DebuggerView.Threads; {
                available_lines--;
                max = workspace.debugger_data.threads.length - 1;
            }
            case DebuggerView.Registers; {
                available_lines--;
                max = workspace.debugger_data.registers.length - 1;
            }
        }

        if max == 0 {
            workspace.debugger_data = {
                view_start_index = 0;
                view_index = 0;
            }
        }
        else {
            new_index = clamp(new_index, 0, max);
            if new_index < workspace.debugger_data.view_start_index {
                workspace.debugger_data.view_start_index = new_index;
            }
            else if new_index - workspace.debugger_data.view_start_index >= available_lines {
                workspace.debugger_data.view_start_index = new_index - available_lines + 1;
            }
            workspace.debugger_data.view_index = new_index;
        }
    }
}

delete_watch_at_current_index(Workspace* workspace) {
    target_index := -1;
    semaphore_wait(&workspace.debugger_data.data_mutex);
    line_index := 0;
    each i in workspace.debugger_data.watches.length {
        watch := &workspace.debugger_data.watches.array[i];
        if line_index == workspace.debugger_data.view_index {
            target_index = i;
            break;
        }
        else if line_index > workspace.debugger_data.view_index {
            break;
        }

        line_index += get_debug_value_lines(&watch.value);
    }
    semaphore_release(&workspace.debugger_data.data_mutex);

    if target_index >= 0 {
        delete_watch(workspace, target_index);
    }
}

delete_watch(Workspace* workspace, int watch_index) {
    semaphore_wait(&workspace.debugger_data.data_mutex);
    defer semaphore_release(&workspace.debugger_data.data_mutex);

    if watch_index < workspace.debugger_data.watches.length {
        watch := &workspace.debugger_data.watches.array[watch_index];
        clear_watch(watch);

        if watch_index < workspace.debugger_data.watches.length - 1 {
            each i in watch_index..workspace.debugger_data.watches.length - 2 {
                workspace.debugger_data.watches.array[i] = workspace.debugger_data.watches.array[i + 1];
            }
        }

        workspace.debugger_data.watches.length--;
    }
}

clear_watch(WatchExpression* watch) {
    free_allocation(watch.expression.data);
    free_allocation(watch.data.data);
    free_allocation(watch.value_data.data);

    watch.expression = empty_string;
    watch.type = empty_string;
    watch.data = empty_string;
    watch.value_data = empty_string;
    clear_debug_value(&watch.value);
}

string get_edit_string() {
    value: string;
    start := 0;

    each i in edit_length {
        char := edit_buffer[i];
        if !is_whitespace(char) {
            if value.data == null {
                value = {
                    length = 1;
                    data = edit_buffer.data + i;
                }
                start = i;
            }
            else {
                value.length = i - start + 1;
            }
        }
    }

    return value;
}

edit_buffer_length := 100; #const
edit_buffer: Array<u8>[edit_buffer_length];
edit_cursor: int;
edit_length: int;

draw_list_line(float y) {
    line_quad: QuadInstanceData = {
        color = appearance.font_color;
        position = {
            x = 0.5;
            y = y - global_font_config.block_y_offset;
        }
        flags = QuadFlags.Solid;
        width = 1.0;
        height = 2.0 / settings.window_height;
    }

    draw_quad(&line_quad, 1);
}

draw_selected_line(float y, bool highlight = false) {
    line_quad: QuadInstanceData = {
        color = appearance.current_line_color;
        position = {
            x = 0.5;
            y = y + global_font_config.block_y_offset;
            z = 0.3;
        }
        flags = QuadFlags.Solid;
        width = 1.0;
        height = global_font_config.line_height;
    }

    if highlight {
        line_quad.color = appearance.font_color;
    }

    draw_quad(&line_quad, 1);
}

int, bool toggle_debug_value(Workspace* workspace, DebugValue* value, int line_index, int current_line, bool expand, string expression, bool from_pointer = false) {
    toggled := false;
    if value.is_struct {
        if value.expanded {
            if !expand && line_index == current_line && !from_pointer {
                value.expanded = false;
                collapse_struct_fields(value);
                toggled = true;
            }
            else {
                if !from_pointer {
                    line_index++;
                }
                each struct_field_value in value.struct_field_values {
                    sub_expression: string;
                    if expand {
                        sub_expression = temp_string(expression, ".", struct_field_value.name);
                    }
                    lines, finished := toggle_debug_value(workspace, &struct_field_value.value, line_index, current_line, expand, sub_expression);
                    line_index = lines;
                    if finished {
                        toggled = true;
                        break;
                    }
                }
            }
        }
        else if expand && line_index == current_line {
            value.expanded = true;
            toggled = true;
        }
        else {
            line_index++;
        }
    }
    else if value.is_pointer {
        if value.expanded {
            if !expand && line_index == current_line {
                value.expanded = false;
                toggled = true;
                if value.pointer_value != null {
                    collapse_struct_fields(value.pointer_value);
                }
            }
            else if value.pointer_value != null && !value.pointer_value.error {
                line_index++;
                sub_expression: string;
                if expand {
                    sub_expression = temp_string(expression, "[0]");
                }
                line_index, toggled = toggle_debug_value(workspace, value.pointer_value, line_index, current_line, expand, sub_expression, true);
            }
        }
        else if expand && line_index == current_line {
            value.expanded = true;
            toggled = true;
            if value.pointer_value == null {
                expression = temp_string(expression, "[0]");
                if !workspace.debugger_data.command_executing {
                    workspace.debugger_data = {
                        parse_status = DebuggerParseStatus.Expression;
                        evaluating_watch = false;
                        target_debug_value = &value.pointer_value;
                    }

                    evaluate_expression(workspace, expression);
                    if value.pointer_value != null && value.pointer_value.is_struct {
                        value.pointer_value.expanded = true;
                    }
                }
            }
        }
        else {
            line_index++;
        }
    }
    else {
        line_index++;
    }

    return line_index, toggled;
}

int get_debug_value_lines(DebugValue* value) {
    line_count := 1;

    if value.is_struct {
        if value.expanded {
            each struct_field_value in value.struct_field_values {
                line_count += get_debug_value_lines(&struct_field_value.value);
            }
        }
    }
    else if value.is_pointer && value.expanded && value.pointer_value != null && !value.pointer_value.error {
        line_count += get_debug_value_lines(value.pointer_value);
    }

    return line_count;
}

collapse_struct_fields(DebugValue* value) {
    each struct_field_value in value.struct_field_values {
        if struct_field_value.value.expanded {
            struct_field_value.value.expanded = false;
            collapse_struct_fields(&struct_field_value.value);
        }
    }
}

float, float, u32, u32, u16 draw_debug_value(Workspace* workspace, DebugValue* value, float x, float y, u32 line_index, u32 available_lines, u16 i, u32 depth = 1, bool from_pointer = false) {
    blank_background: Vector4;

    if value.is_struct {
        value_separation := 2;
        if !value.expanded && line_index >= i {
            render_text("{", settings.font_size, x, y, appearance.font_color, blank_background);
            x += 2 * global_font_config.quad_advance;
            value_separation = 1;
        }

        if value.expanded && available_lines > 0 && !from_pointer {
            if line_index >= i {
                draw_list_line(y);
                available_lines--;
                y -= global_font_config.line_height;
                i++;
            }
            x = depth * 2 * global_font_config.quad_advance;
            line_index++;
        }

        each struct_field_value, j in value.struct_field_values {
            if value.expanded {
                if available_lines <= 0 break;
            }
            else if x >= 1.0 {
                break;
            }

            if line_index >= i {
                if value.expanded && workspace.debugger_data.views_focused && i == workspace.debugger_data.view_index {
                    draw_selected_line(y);
                }

                render_text(struct_field_value.name, settings.font_size, x, y, appearance.font_color, blank_background);

                x += (struct_field_value.name.length + value_separation - 1) * global_font_config.quad_advance;
                render_text("=", settings.font_size, x, y, appearance.font_color, blank_background);
            }

            x += value_separation * global_font_config.quad_advance;
            x, y, line_index, available_lines, i = draw_debug_value(workspace, &struct_field_value.value, x, y, line_index, available_lines, i, depth + 1);

            if value.expanded {
                if j < value.struct_field_values.length - 1 {
                    if line_index >= i && available_lines > 0 {
                        i++;
                        draw_list_line(y);
                        available_lines--;
                        y -= global_font_config.line_height;
                    }
                    x = depth * 2 * global_font_config.quad_advance;
                    line_index++;
                }
            }
            else {
                x += global_font_config.quad_advance;
            }
        }

        if !value.expanded && line_index >= i && x < 1.0 {
            render_text("}", settings.font_size, x, y, appearance.font_color, blank_background);
        }
    }
    else if line_index >= i {
        if depth > 1 && workspace.debugger_data.views_focused && i == workspace.debugger_data.view_index {
            draw_selected_line(y);
        }

        render_text(value.value, settings.font_size, x, y, appearance.font_color, blank_background);
        x += value.value.length * global_font_config.quad_advance;
    }

    if value.is_pointer && value.expanded && value.pointer_value != null {
        if value.pointer_value.error {
            if line_index >= i {
                render_text(" -> ??", settings.font_size, x, y, appearance.font_color, blank_background);
            }
        }
        else if available_lines > 0 {
            if line_index >= i {
                i++;
                draw_list_line(y);
                available_lines--;
                y -= global_font_config.line_height;
            }
            line_index++;
            x = depth * 2 * global_font_config.quad_advance;

            x, y, line_index, available_lines, i = draw_debug_value(workspace, value.pointer_value, x, y, line_index, available_lines, i, depth, true);
        }
    }

    return x, y, line_index, available_lines, i;
}

void* debugger_thread(void* data) {
    workspace := cast(Workspace*, data);
    defer {
        workspace.debugger_data.parse_status = DebuggerParseStatus.None;
        workspace.debugger_data.running = false;
        trigger_window_update();
    }

    clear_debugger_buffer_window(workspace);

    found_executable := false;
    executable, args: string;
    each i in workspace.local_settings.debug_command.length {
        char := workspace.local_settings.debug_command[i];
        if found_executable {
            if char == ' ' {
                args = {
                    length = workspace.local_settings.debug_command.length - i;
                    data = workspace.local_settings.debug_command.data + i;
                }
                break;
            }
            else {
                executable.length++;
            }
        }
        else if char != ' ' {
            found_executable = true;
            executable = {
                length = 1;
                data = workspace.local_settings.debug_command.data + i;
            }
        }
    }

    #if os == OS.Windows {
        if !ends_with(executable, ".exe") {
            executable = temp_string(executable, ".exe");
        }
    }

    command := temp_string("lldb -- ", executable, args);
    workspace.debugger_data.started = start_command(command, workspace.directory, &workspace.debugger_data.process, true, false);

    if !workspace.debugger_data.started {
        workspace.debugger_data.failed_to_start = true;
        return null;
    }

    buf: CArray<u8>[16000];
    success, text := read_from_output_pipe(&workspace.debugger_data.process, &buf, buf.length);
    add_to_debugger_buffer(workspace, text);

    buffer := workspace.scratch_buffer.next;
    while buffer {
        lock_buffer_read(buffer);
        if !buffer.closed {
            breakpoint := buffer.breakpoints;
            while breakpoint {
                if breakpoint.active {
                    command = format_string("b %:%\n", allocate, buffer.relative_path, breakpoint.line);
                    send_command_to_debugger(workspace, command);
                    free_allocation(command.data);
                }

                breakpoint = breakpoint.next;
            }
        }
        unlock_buffer_read(buffer);
        buffer = buffer.next;
    }

    send_command_to_debugger(workspace, "target stop-hook add\n");
    send_command_to_debugger(workspace, "source info\n");
    send_command_to_debugger(workspace, "bt\n");
    send_command_to_debugger(workspace, "register read\n");
    send_command_to_debugger(workspace, "thread list\n");
    #if os == OS.Linux {
        send_command_to_debugger(workspace, "frame variable -A -D 1000\n");
    }
    send_command_to_debugger(workspace, "DONE\n");

    start_debugger_command(workspace);

    cursor := 0;
    while workspace.debugger_data.running {
        success, text = read_from_output_pipe(&workspace.debugger_data.process, &buf, buf.length, cursor);

        if !success break;

        if workspace.debugger_data.wait_for_full_output {
            sleep(20);
            pending := output_pipe_has_pending_data(&workspace.debugger_data.process);
            cursor = text.length;

            if pending && cursor < buf.length {
                continue;
            }

            workspace.debugger_data.wait_for_full_output = false;
        }

        if !parse_debugger_output(workspace, text) {
            add_to_debugger_buffer(workspace, text);
        }

        cursor = 0;
    }

    close_process_and_get_exit_code(&workspace.debugger_data.process, &workspace.debugger_data.exit_code);
    workspace.debugger_data.exited = true;

    log("lldb exited with code %\n", workspace.debugger_data.exit_code);
    return null;
}

exit_debugger(int thread, JobData data) {
    workspace: Workspace* = data.pointer;

    escape_debugger(workspace);
    send_command_to_debugger(workspace, "kill\n");
    send_command_to_debugger(workspace, "quit\n");
    workspace.debugger_data.running = false;

    trigger_window_update();
}

escape_debugger(Workspace* workspace) {
    workspace.debugger_data.skip_next_stop = true;

    #if os == OS.Windows {
        send_command_to_debugger(workspace, "process interrupt\n");
    }
    #if os == OS.Linux {
        kill(workspace.debugger_data.process.pid, LinuxSignal.SIGINT);
    }

    sleep(200);
    workspace.debugger_data.command_executing = false;
}

start_debugger_command(Workspace* workspace) {
    send_command_to_debugger(workspace, "r\n");
    workspace.debugger_data = {
        command_executing = true;
        command_exited = false;
    }
}

continue_debugger(Workspace* workspace) {
    if !workspace.debugger_data.command_executing && workspace.debugger_data.parse_status == DebuggerParseStatus.None {
        send_command_to_debugger(workspace, "c\n");
        workspace.debugger_data.command_executing = true;
    }
}

send_command_to_debugger(Workspace* workspace, string command) {
    semaphore_wait(&workspace.debugger_data.send_mutex);
    defer semaphore_release(&workspace.debugger_data.send_mutex);

    #if os == OS.Windows {
        WriteFile(workspace.debugger_data.process.input_pipe, command.data, command.length, null, null);
    }
    #if os == OS.Linux {
        write(workspace.debugger_data.process.input_pipe, command.data, command.length);
    }
}

bool parse_debugger_output(Workspace* workspace, string text) {
    if workspace.debugger_data.parse_status == DebuggerParseStatus.None {
        while text.length > 0 {
            clear_start_of_line(&text);
            clear_lldb_from_line(&text);

            source_info_start := "Lines found in module "; #const
            if starts_with(text, source_info_start) {
                // Execution is paused, start parsing the program state
                workspace.debugger_data.command_executing = false;
                workspace.debugger_data.parse_status = DebuggerParseStatus.Source;
                break;
            }
            else if starts_with(text, "* thread #") {
                workspace.debugger_data.command_executing = false;
                workspace.debugger_data.parse_status = DebuggerParseStatus.StackTrace;
                break;
            }
            else if starts_with(text, "General Purpose Registers:") {
                workspace.debugger_data.command_executing = false;
                workspace.debugger_data.parse_status = DebuggerParseStatus.Registers;
                break;
            }
            else if starts_with(text, "Process ") {
                process := "Process "; #const
                i := process.length;
                parsing_pid := true;
                parsing_status := false;
                while i < text.length {
                    char := text[i];
                    if char == ' ' {
                        if parsing_pid {
                            parsing_pid = false;
                            parsing_status = true;
                        }
                    }
                    else if parsing_pid && (char < '0' || char > '9') {
                        break;
                    }
                    else if parsing_status {
                        status: string = { length = text.length - i; data = text.data + i; }
                        if starts_with(status, "stopped") {
                            return true;
                        }
                        else if starts_with(status, "exited") {
                            workspace.debugger_data.command_executing = false;
                            workspace.debugger_data.command_exited = true;
                        }

                        break;
                    }

                    i++;
                }

                return false;
            }
            else if string_contains(text, "Lines found in module ") {
                move_to_next_line(&text);
            }
            else {
                return false;
            }
        }

        if text.length == 0 return false;
    }

    switch workspace.debugger_data.parse_status {
        case DebuggerParseStatus.Expression;
        case DebuggerParseStatus.Variables;
        case DebuggerParseStatus.SetValue; {
            while clear_lldb_line(&text) {}
        }
        default; {
            clear_lldb_from_line(&text);
        }
    }

    if text.length == 0 && workspace.debugger_data.parse_status != DebuggerParseStatus.Variables && workspace.debugger_data.parse_status != DebuggerParseStatus.SetValue return true;

    remainder: string;
    semaphore_wait(&workspace.debugger_data.data_mutex);

    switch workspace.debugger_data.parse_status {
        case DebuggerParseStatus.Source; {
            // Lines found in module `editor
            // [0x000000000041ad44-0x000000000041ad59): /home/evan/editor/src/buffers.ol:3:5
            workspace.debugger_data.paused_buffer = null;

            move_to_next_line(&text);
            text_parts := split_string(text, ' ');
            if text_parts.length >= 2 {
                location := text_parts[1];
                each k in location.length {
                    if location[k] == '\n' || location[k] == '\r' {
                        location.length = k;
                        break;
                    }
                }
                trim_whitespace_from_end(&location);
                if starts_with(location, workspace.directory) && workspace.directory.length < location.length {
                    location.length -= workspace.directory.length + 1;
                    location.data += workspace.directory.length + 1;
                }

                colon_1 := -1;
                colon_2 := -1;
                j := location.length - 1;
                while j >= 0 {
                    if location[j] == ':' {
                        if colon_1 < 0 {
                            colon_1 = j;
                        }
                        else {
                            colon_2 = j;
                            break;
                        }
                    }
                    else if location[j] == '\\' || location[j] == '/' {
                        break;
                    }
                    j--;
                }

                file_end := colon_2;
                if file_end < 0 file_end = colon_1;
                if file_end > 0 {
                    file: string = { length = file_end; data = location.data; }
                    line_start := file_end + 1;
                    line_end := location.length;
                    if colon_2 >= 0 line_end = colon_1;
                    line_number: string = { length = line_end - line_start; data = location.data + line_start; }

                    each i in file.length {
                        if file[i] == '\\' {
                            file[i] = '/';
                        }
                    }

                    line := 0;
                    each i in line_number.length {
                        char := line_number[i];
                        if char >= '0' && char <= '9' {
                            line *= 10;
                            line += char - '0';
                        }
                        else {
                            break;
                        }
                    }

                    semaphore_release(&workspace.debugger_data.data_mutex);

                    paused_buffer := find_workspace_buffer(workspace, file);
                    if paused_buffer == null {
                        paused_buffer = get_or_open_file_buffer(workspace, file, file, true, false, true);
                    }

                    buffer_window: BufferWindow*;
                    if paused_buffer != null {
                        buffer_window = open_buffer_window(workspace, paused_buffer);
                    }

                    if buffer_window != null {
                        buffer_window.line = line - 1;
                        adjust_start_line(buffer_window);
                    }

                    semaphore_wait(&workspace.debugger_data.data_mutex);
                    workspace.debugger_data.paused_buffer = paused_buffer;
                    workspace.debugger_data.paused_line = line;
                }
            }

            move_to_next_line(&text);
            if text.length > 0 {
                remainder = text;
            }

            workspace.debugger_data.parse_status = DebuggerParseStatus.StackTrace;
        }
        case DebuggerParseStatus.StackTrace; {
            // * thread #1, name = 'editor', stop reason = breakpoint 1.1
            //   * frame #0: 0x000000000041ad44 editor`draw_buffers at buffers.ol:3:5
            //     frame #1: 0x000000000040dcaf editor`main at main.ol:78:17
            //     frame #2: 0x00000000004055a1 editor`__start(argc=2, argv=0x00007fffffffd128) at runtime.ol:296:5
            //     frame #3: 0x00000000004596dd editor`_start + 13
            move_to_next_line(&text);

            old_stack_frames_data := workspace.debugger_data.stack_frames_data;

            allocate_strings(&text);
            workspace.debugger_data = {
                stack_frames = { length = 0; }
                max_function_length = "Function ".length;
                max_location_length = "Location ".length;
                stack_frames_data = text;
            }

            if !string_is_empty(old_stack_frames_data) {
                free_allocation(old_stack_frames_data.data);
            }

            lines := split_string(text);
            each line in lines {
                if starts_with(line, "(lldb) General Purpose Registers:") || starts_with(line, "General Purpose Registers:") {
                    offset := cast(u64, line.data) - cast(u64, text.data);
                    remainder = { length = text.length - offset; data = line.data; }
                    break;
                }

                if line.length > 11 && starts_with(line, "  ") {
                    frame: StackFrame = { active = line[2] == '*'; }

                    line_start := "    frame #"; #const
                    i := line_start.length;
                    while i < line.length {
                        char := line[i++];
                        if char >= '0' && char <= '9' {
                            frame.index *= 10;
                            frame.index += char - '0';
                        }
                        else {
                            break;
                        }
                    }

                    i += 3;
                    while i < line.length {
                        char := line[i++];
                        if char >= '0' && char <= '9' {
                            frame.address *= 16;
                            frame.address += char - '0';
                        }
                        else if char >= 'A' && char <= 'F' {
                            frame.address *= 16;
                            frame.address += char - '7';
                        }
                        else if char >= 'a' && char <= 'f' {
                            frame.address *= 16;
                            frame.address += char - 'W';
                        }
                        else {
                            break;
                        }
                    }

                    i++;
                    while i < line.length {
                        char := line[i];
                        if char == '`' && frame.function.length == 0 {
                            frame.function.data = line.data + i + 1;
                        }
                        else if frame.function.data {
                            if char == '(' || char == ' ' {
                                break;
                            }
                            else {
                                frame.function.length++;
                            }
                        }

                        i++;
                    }

                    while i < line.length {
                        sub_line: string = { length = line.length - i; data = line.data + i; }
                        location_start := " at "; #const
                        if starts_with(sub_line, location_start) {
                            sub_line.length -= location_start.length;
                            sub_line.data += location_start.length;
                            frame.location = sub_line;
                            break;
                        }
                        i++;
                    }

                    trim_whitespace_from_end(&frame.location);
                    if frame.function.length + 1 > workspace.debugger_data.max_function_length {
                        workspace.debugger_data.max_function_length = frame.function.length + 1;
                    }

                    if frame.location.length + 1 > workspace.debugger_data.max_location_length {
                        workspace.debugger_data.max_location_length = frame.location.length + 1;
                    }

                    add_to_array(&workspace.debugger_data.stack_frames, frame);
                }
            }

            workspace.debugger_data.parse_status = DebuggerParseStatus.Registers;
        }
        case DebuggerParseStatus.Registers; {
            // General Purpose Registers:
            //        rax = 0x0000000000000000
            //        rbx = 0x0000000000000000
            //        rcx = 0xff0000000000000a
            //        rdx = 0x000000000047b8e0  editor`__bss_start + 37888
            //        rdi = 0x00000000000001ff
            //        rsi = 0x0000000000002300
            //        rbp = 0x00007fffffffd120
            //        rsp = 0x00007fffffffcfd0
            //         r8 = 0x00007fffd830d000
            //         r9 = 0x0000000000000000
            //        r10 = 0x0000000000000000
            //        r11 = 0x0000000000000000
            //        r12 = 0x00000000004596d0  editor`_start
            //        r13 = 0x00007fffffffd120
            //        r14 = 0x0000000000000000
            //        r15 = 0x0000000000000000
            //        rip = 0x000000000041ad44  editor`draw_buffers + 4 at buffers.ol:3:5
            //     rflags = 0x0000000000000202
            //         cs = 0x0000000000000033
            //         fs = 0x0000000000000000
            //         gs = 0x0000000000000000
            //         ss = 0x000000000000002b
            //    fs_base = 0x00007ffff76f2340
            //    gs_base = 0x0000000000000000
            //         ds = 0x0000000000000000
            //         es = 0x0000000000000000
            move_to_next_line(&text);

            initial := workspace.debugger_data.registers.length == 0;
            index := 0;
            lines := split_string(text);
            each line in lines {
                if starts_with(line, "(lldb) Process ") || starts_with(line, "Process ") {
                    offset := cast(u64, line.data) - cast(u64, text.data);
                    remainder = { length = text.length - offset; data = line.data; }
                    break;
                }

                if line.length > 0 && string_contains(line, " = ") {
                    register: Register*;
                    i := 0;
                    if initial {
                        value: Register;

                        while i < line.length {
                            char := line[i];
                            if char == ' ' {
                                if value.name.length > 0 {
                                    allocate_strings(&value.name);
                                    i += 4;
                                    break;
                                }
                            }
                            else {
                                if value.name.length == 0 {
                                    value.name.data = line.data + i;
                                }
                                value.name.length++;
                            }

                            i++;
                        }

                        register = &value;
                    }
                    else {
                        if index >= workspace.debugger_data.registers.length break;
                        register = &workspace.debugger_data.registers.array[index++];
                        register.size = 0;
                        register.value = 0;

                        while i < line.length {
                            char := line[i++];
                            if char == '=' {
                                i += 2;
                                break;
                            }
                        }
                    }

                    base, size_factor: u8;
                    while i < line.length {
                        char := line[i++];
                        if base == 0 {
                            switch char {
                                case 'b'; {
                                    base = 2;
                                    size_factor = 1;
                                }
                                case 'x'; {
                                    base = 16;
                                    size_factor = 4;
                                }
                            }
                        }
                        else {
                            if char >= '0' && char <= '9' {
                                register.value *= base;
                                register.value += char - '0';
                                register.size += size_factor;
                            }
                            else if char >= 'A' && char <= 'F' {
                                register.value *= base;
                                register.value += char - '7';
                                register.size += size_factor;
                            }
                            else if char >= 'a' && char <= 'f' {
                                register.value *= base;
                                register.value += char - 'W';
                                register.size += size_factor;
                            }
                            else {
                                break;
                            }
                        }
                    }

                    if initial {
                        add_to_array(&workspace.debugger_data.registers, *register);
                    }
                }
            }

            workspace.debugger_data.parse_status = DebuggerParseStatus.Threads;
        }
        case DebuggerParseStatus.Threads; {
            // Process 14109 stopped
            // * thread #1: tid = 14109, 0x000000000041ad44 editor`draw_buffers at buffers.ol:3:5, name = 'editor', stop reason = breakpoint 1.1
            //   thread #2: tid = 14216, 0x00000000004455d5 editor`semaphore_wait(semaphore=0x000000000046fc30) at thread.ol:55:13, name = 'editor'
            //   thread #3: tid = 14217, 0x00000000004455d5 editor`semaphore_wait(semaphore=0x000000000046fc30) at thread.ol:55:13, name = 'editor'
            //   thread #4: tid = 14218, 0x00000000004455d5 editor`semaphore_wait(semaphore=0x000000000046fc30) at thread.ol:55:13, name = 'editor'
            //   thread #5: tid = 14219, 0x00000000004455d5 editor`semaphore_wait(semaphore=0x000000000046fc30) at thread.ol:55:13, name = 'editor'
            //   thread #6: tid = 14220, 0x00000000004455d5 editor`semaphore_wait(semaphore=0x000000000046fc30) at thread.ol:55:13, name = 'editor'
            //   thread #7: tid = 14221, 0x00000000004455d5 editor`semaphore_wait(semaphore=0x000000000046fc30) at thread.ol:55:13, name = 'editor'
            //   thread #8: tid = 14222, 0x0000Threads, Threads, r`semaphore_wait(semaphore=0x000000000046fc30) at thread.ol:55:13, name = 'editor'
            //   thread #9: tid = 14223, 0x00000000004455d5 editor`semaphore_wait(semaphore=0x000000000046fc30) at thread.ol:55:13, name = 'editor'
            //   thread #10: tid = 14224, 0x00000000004455d5 editor`semaphore_wait(semaphore=0x000000000046e020) at thread.ol:55:13, name = 'editor'
            //   thread #11: tid = 14225, 0x00000000004455d5 editor`semaphore_wait(semaphore=0x000000000046e020) at thread.ol:55:13, name = 'editor'
            //   thread #12: tid = 14226, 0x00000000004455d5 editor`semaphore_wait(semaphore=0x000000000046e020) at thread.ol:55:13, name = 'editor'
            //   thread #13: tid = 14227, 0x00000000004455d5 editor`semaphore_wait(semaphore=0x000000000046e020) at thread.ol:55:13, name = 'editor'
            //   thread #14: tid = 14228, 0x00000000004455d5 editor`semaphore_wait(semaphore=0x000000000046e020) at thread.ol:55:13, name = 'editor'
            //   thread #15: tid = 14229, 0x00000000004455d5 editor`semaphore_wait(semaphore=0x000000000046e020Threads, Threads, 13, name = 'editor'
            //   thread #16: tid = 14230, 0x00000000004455d5 editor`semaphore_wait(semaphore=0x000000000046e020) at thread.ol:55:13, name = 'editor'
            //   thread #17: tid = 14289, 0x00007ffff7cdf9f2 libc.so.6`__syscall_cancel_arch at syscall_cancel.S:56, name = 'editor:disk$0'
            //   thread #18: tid = 14290, 0x00007ffff7cdf9f2 libc.so.6`__syscall_cancel_arch at syscall_cancel.S:56, name = 'editor:disk$0'
            //   thread #19: tid = 14291, 0x00007ffff7cdf9f2 libc.so.6`__syscall_cancel_arch at syscall_cancel.S:56, name = 'editor:disk$0'
            //   thread #20: tid = 14292, 0x00007ffff7cdf9f2 libc.so.6`__syscall_cancel_arch at syscall_cancel.S:56, name = 'editor:disk$0'
            //   thread #23: tid = 14295, 0x00007ffff7cdf9f2 libc.so.6`__syscall_cancel_arch at syscall_cancel.S:56, name = 'editor'
            //   thread #24: tid = 14298, 0x00007ffff7cdf9f2 libc.so.6`__syscall_cancel_arch at syscall_cancel.S:56, name = 'editor'
            //   thread #25: tid = 14319, 0x00007ffff7cdf9f2 libc.so.6`__syscall_cancel_arch at syscall_canThreads, WSI swapchain q'
            //   thread #26: tid = 14320, 0x00007ffff7cdf9f2 libc.so.6`__syscall_cancel_arch at syscall_cancel.S:56, name = 'WSI swapchain e'
            move_to_next_line(&text);

            workspace.debugger_data.threads.length = 0;
            lines := split_string(text);
            each line in lines {
                #if os == OS.Linux {
                    if line.length > 0 && line[0] == '(' && !starts_with(line, "(lldb)") {
                        offset := cast(u64, line.data) - cast(u64, text.data);
                        remainder = { length = text.length - offset; data = line.data; }
                        break;
                    }
                }

                if line.length > 0 && string_contains(line, ": tid = ") {
                    thread: Thread = { active = line[0] == '*'; }

                    line_start := "  thread #"; #const
                    i := line_start.length;
                    while i < line.length {
                        char := line[i++];
                        if char >= '0' && char <= '9' {
                            thread.number *= 10;
                            thread.number += char - '0';
                        }
                        else {
                            break;
                        }
                    }

                    i += 7;
                    first := true;
                    base := 10;
                    while i < line.length {
                        char := line[i++];
                        if first {
                            first = false;
                            if char == '0' {
                                base = 16;
                                i++;
                                continue;
                            }
                        }

                        if char >= '0' && char <= '9' {
                            thread.id *= base;
                            thread.id += char - '0';
                        }
                        else if base == 16 {
                            if char >= 'A' && char <= 'F' {
                                thread.id *= 16;
                                thread.id += char - '7';
                            }
                            else if char >= 'a' && char <= 'f' {
                                thread.id *= 16;
                                thread.id += char - 'W';
                            }
                            else {
                                break;
                            }
                        }
                        else {
                            break;
                        }
                    }

                    add_to_array(&workspace.debugger_data.threads, thread);
                }
            }

            #if os == OS.Windows {
                if !workspace.debugger_data.skip_next_stop {
                    workspace.debugger_data.parse_status = DebuggerParseStatus.Variables;
                    workspace.debugger_data.wait_for_full_output = true;
                    send_command_to_debugger(workspace, "frame variable -A -D 1000\n");
                }
                else {
                    workspace.debugger_data.parse_status = DebuggerParseStatus.None;
                }
                workspace.debugger_data.skip_next_stop = false;
            }
            #if os == OS.Linux {
                workspace.debugger_data.parse_status = DebuggerParseStatus.Variables;
            }
        }
        case DebuggerParseStatus.Variables; {
            // (Workspace *) workspace = 0xff0000000000000a
            // (BufferWindow *) bottom_window = 0x00000000004795e0
            // (bool) bottom_focused = true
            allocate_strings(&text);

            old_local_variables_length := workspace.debugger_data.local_variables.length;
            old_local_variables_data := workspace.debugger_data.local_variables_data;

            workspace.debugger_data.local_variables.length = 0;
            workspace.debugger_data.local_variables_data = text;

            each i in old_local_variables_length {
                clear_debug_value(&workspace.debugger_data.local_variables.array[i].value);
            }
            if !string_is_empty(old_local_variables_data) {
                free_allocation(old_local_variables_data.data);
            }

            parsing_type := true;
            parsing_name, parsing_value, parse_value_to_eol, in_string, escape, reset := false;
            struct_depth, paren_depth := 0;
            variable: LocalVariable;
            i := 0;
            while i < text.length {
                char := text[i++];
                if parsing_type {
                    if paren_depth == 0 {
                        if char == '\r' || char == '\n' {
                            continue;
                        }

                        line_slice: string = { length = text.length - (i - 1); data = text.data + i - 1; }
                        if char != '(' || starts_with(line_slice, "(lldb)") {
                            while i < text.length && text[i] != '\n' {
                                i++;
                            }
                            continue;
                        }

                        variable.type.data = text.data + i;
                        paren_depth = 1;
                    }
                    else if char == '(' {
                        variable.type.length++;
                        paren_depth++;
                    }
                    else if char == ')' {
                        paren_depth--;
                        if paren_depth == 0 {
                            parsing_type = false;
                            parsing_name = true;
                        }
                        else {
                            variable.type.length++;
                        }
                    }
                    else {
                        variable.type.length++;
                    }
                }
                else if parsing_name {
                    if char == ' ' {
                        if variable.name.length {
                            parsing_name = false;
                            parsing_value = true;
                        }
                    }
                    else {
                        if variable.name.data == null {
                            variable.name.data = text.data + i - 1;
                        }
                        variable.name.length++;
                    }
                }
                else if parsing_value {
                    i++;
                    variable.value = parse_debug_value(text, &i);

                    parsing_value = false;
                    parsing_type = true;
                    add_to_array(&workspace.debugger_data.local_variables, variable);

                    variable = {
                        name = { length = 0; data = null; }
                        type = { length = 0; data = null; }
                    }
                }
            }

            workspace.debugger_data.command_executing = false;
            workspace.debugger_data.parse_status = DebuggerParseStatus.None;
            if workspace.debugger_data.watches.length > 0 {
                trigger_load_watches(workspace);
            }
        }
        case DebuggerParseStatus.Expression; {
            // Ex 1:
            // (BufferWindow) {
            //   cursor = 257
            //   line = 0
            //   start_line = 17
            //   buffer_index = 0
            //   hex_view = true
            //   start_byte = 32767
            //   previous = 0x0000000000000006
            // Ex 2:
            // (unsigned int) 1
            // Ex 3:
            // (BufferWindow *) 0x00000000004795e0
            // Ex 4 (Error case):
            // error: Couldn't apply expression side effects : Couldn't dematerialize a result variable: couldn't read its memory
            watch: WatchExpression*;
            if workspace.debugger_data.evaluating_watch {
                if workspace.debugger_data.watch_index >= workspace.debugger_data.watches.length {
                    workspace.debugger_data.parse_status = DebuggerParseStatus.None;
                    semaphore_release(&workspace.debugger_data.data_mutex);
                    return true;
                }
                watch = &workspace.debugger_data.watches.array[workspace.debugger_data.watch_index];
                if !watch.parsing {
                    watch.parsing = true;
                    watch.error = false;
                    workspace.debugger_data.parsing_type = true;
                    workspace.debugger_data.parsing_value = false;
                    workspace.debugger_data.set_is_struct = false;
                    clear_debug_value(&watch.value);
                }
            }
            else if !workspace.debugger_data.parsing_type && !workspace.debugger_data.parsing_value {
                workspace.debugger_data.parsing_type = true;
            }

            if workspace.debugger_data.parsing_type && (text.length == 0 || text[0] != '(') {
                if workspace.debugger_data.evaluating_watch {
                    watch.error = true;
                }
                workspace.debugger_data.parsing_type = false;
            }
            else {
                if workspace.debugger_data.evaluating_watch {
                    allocate_strings(&text);
                    if workspace.debugger_data.parsing_type {
                        if !string_is_empty(watch.data) {
                            watch.type = { length = 0; data = null; }
                            free_allocation(watch.data.data);
                        }
                        if !string_is_empty(watch.value_data) {
                            free_allocation(watch.value_data.data);
                            watch.value_data = empty_string;
                        }
                        watch.data = text;
                    }
                    else if workspace.debugger_data.parsing_value {
                        if !string_is_empty(watch.value_data) {
                            free_allocation(watch.value_data.data);
                        }
                        watch.value_data = text;
                    }
                }

                i := 0;
                while i < text.length {
                    if workspace.debugger_data.parsing_type {
                        char := text[i++];
                        if char == '(' {
                            if workspace.debugger_data.evaluating_watch {
                                watch.type.data = text.data + i;
                            }
                        }
                        else if char == ')' {
                            i++;
                            workspace.debugger_data.parsing_type = false;
                            workspace.debugger_data.parsing_value = true;
                        }
                        else if workspace.debugger_data.evaluating_watch {
                            watch.type.length++;
                        }
                    }
                    else if workspace.debugger_data.parsing_value {
                        char := text[i];
                        if char == '{' && i == text.length - 1 {
                            workspace.debugger_data.set_is_struct = true;
                        }
                        else {
                            if !workspace.debugger_data.evaluating_watch {
                                allocate_strings(&text);
                            }

                            value := parse_debug_value(text, &i, workspace.debugger_data.set_is_struct);

                            if workspace.debugger_data.evaluating_watch {
                                watch.value = value;
                            }
                            else {
                                allocated_value := new<DebugValue>();
                                *allocated_value = value;
                                allocated_value.data = text;
                                *workspace.debugger_data.target_debug_value = allocated_value;
                            }
                            workspace.debugger_data.parsing_value = false;
                        }
                        break;
                    }
                }
            }

            if !workspace.debugger_data.parsing_type && !workspace.debugger_data.parsing_value {
                if watch {
                    watch.parsing = false;
                }
                workspace.debugger_data.parse_status = DebuggerParseStatus.None;
            }
        }
        case DebuggerParseStatus.SetValue; {
            workspace.debugger_data = {
                set_variable_error = starts_with(text, "error:");
                parse_status = DebuggerParseStatus.None;
            }
            semaphore_release(&workspace.debugger_data.data_mutex);
            return false;
        }
    }

    semaphore_release(&workspace.debugger_data.data_mutex);

    if remainder.length > 0 {
        parse_debugger_output(workspace, remainder);
    }

    trigger_window_update();
    return true;
}

debug_line_start := "(lldb)"; #const

bool clear_lldb_line(string* text) {
    clear_start_of_line(text);
    if starts_with(*text, debug_line_start) {
        move_to_next_line(text);
        return true;
    }

    return false;
}

clear_lldb_from_line(string* text) {
    clear_start_of_line(text);
    if starts_with(*text, debug_line_start) {
        text.length -= debug_line_start.length;
        text.data += debug_line_start.length;

        clear_start_of_line(text);
    }
}

clear_start_of_line(string* text) {
    i := 0;
    while i < text.length {
        if !is_whitespace(text.data[i]) {
            break;
        }
        i++;
    }
    text.length -= i;
    text.data += i;
}

move_to_next_line(string* value) {
    i := 0;
    while i < value.length {
        char := value.data[i++];
        if char == '\n' {
            break;
        }
    }

    value.length -= i;
    value.data += i;
}

clear_debug_value(DebugValue* value) {
    if value.is_struct {
        each struct_field_value in value.struct_field_values {
            clear_debug_value(&struct_field_value.value);
        }

        free_allocation(value.struct_field_values.data);
        value.struct_field_values.data = null;
        value.struct_field_values.length = 0;
        value.is_struct = false;
    }

    if value.pointer_value {
        clear_debug_value(value.pointer_value);
        free_allocation(value.pointer_value);
        value.pointer_value = null;
    }

    if value.data.length > 0 {
        free_allocation(value.data.data);
        value.data = { length = 0; data = null; }
    }
}

DebugValue parse_debug_value(string text, int* index, bool set_is_struct = false) {
    value: DebugValue;
    struct_field_value: StructFieldDebugValue;

    first := true;
    i := *index;

    if set_is_struct {
        value.is_struct = true;
        first = false;
    }

    while i < text.length {
        char := text[i];
        if first {
            if char == '{' {
                value.is_struct = true;
            }
            else {
                value.value = {
                    length = 1;
                    data = text.data + i;
                }
            }

            first = false;
        }
        else if !value.is_struct {
            if char == '\n' {
                trim_whitespace_from_end(&value.value);
                break;
            }
            else {
                value.value.length++;

                if value.value == "0x" {
                    value.is_pointer = true;
                }
            }
        }
        else {
            if struct_field_value.name.length == 0 {
                if char == '}' {
                    break;
                }
                else if !is_whitespace(char) {
                    struct_field_value.name = {
                        length = 1;
                        data = text.data + i;
                    }
                }
            }
            else if char == ' ' {
                i += 3;
                struct_field_value.value = parse_debug_value(text, &i);
                array_insert(&value.struct_field_values, struct_field_value, allocate, reallocate);

                struct_field_value.name = empty_string;
            }
            else {
                struct_field_value.name.length++;
            }
        }

        i++;
    }

    *index = i;

    return value;
}

add_to_array<T>(DynamicArray<T>* array, T value) {
    block_size := 10; #const
    if array.length == array.array.length {
        array_resize(&array.array, array.length + block_size, allocate, reallocate);
    }

    array.array[array.length++] = value;
}

trigger_load_watches(Workspace* workspace) {
    if !workspace.debugger_data.command_executing {
        data: JobData;
        data.pointer = workspace;
        queue_work(load_watches, data);
    }
}

load_watches(int thread, JobData data) {
    workspace: Workspace* = data.pointer;

    i := 0;
    while workspace.debugger_data.running && !workspace.debugger_data.exited {
        expression: string;
        semaphore_wait(&workspace.debugger_data.data_mutex);
        if i < workspace.debugger_data.watches.length {
            expression = copy_string(workspace.debugger_data.watches.array[i].expression);
        }
        semaphore_release(&workspace.debugger_data.data_mutex);

        if string_is_empty(expression) break;

        evaluate_watch(workspace, i, expression);
        free_allocation(expression.data);
        i++;
    }

    adjust_view_index(workspace);
    trigger_window_update();
}

evaluate_watch(Workspace* workspace, int index, string expression) {
    workspace.debugger_data = {
        parse_status = DebuggerParseStatus.Expression;
        wait_for_full_output = true;
        evaluating_watch = true;
        watch_index = index;
    }

    evaluate_expression(workspace, expression);
}

evaluate_expression(Workspace* workspace, string expression) {
    command := temp_string("dwim-print -A -D 1000 -- ", expression, "\n");
    send_command_to_debugger(workspace, command);

    wait_for_debugger_parse(workspace);
}

bool wait_for_debugger_parse(Workspace* workspace) {
    while workspace.debugger_data.parse_status != DebuggerParseStatus.None {
        if !workspace.debugger_data.running || workspace.debugger_data.exited {
            workspace.debugger_data.parse_status = DebuggerParseStatus.None;
            return false;
        }
        sleep(1);
    }

    return true;
}

add_to_debugger_buffer(Workspace* workspace, string text) {
    line := add_text_to_end_of_buffer(&workspace.debugger_data.buffer, text, true);
    workspace.debugger_data.buffer_window.line = workspace.debugger_data.buffer.line_count - 1;
    workspace.debugger_data.buffer_window.cursor = line.length;
    adjust_start_line(&workspace.debugger_data.buffer_window);
    trigger_window_update();
}

clear_debugger_buffer_window(Workspace* workspace) {
    clear_buffer_and_window(&workspace.debugger_data.buffer, &workspace.debugger_data.buffer_window);
}

string get_debugger_buffer_title() {
    workspace := get_workspace();

    if workspace.debugger_data.failed_to_start {
        return "Failed to start lldb";
    }

    if !workspace.debugger_data.command_executing {
        return "Execution paused";
    }

    if workspace.debugger_data.exited {
        return format_string("lldb exited, code %", temp_allocate, workspace.debugger_data.exit_code);
    }

    return "Running debugger";
}
