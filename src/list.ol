start_list_mode(string title, ListEntries entries, ListTotal total, Callback load_entry, ListFilter filter, ListDrawEntry draw = null, ListEntrySelect select = null, ListEntryAction action = null, ListCleanup cleanup = null, string initial_value = empty_string, bool* loading = null) {
    list = {
        displaying = true;
        browsing = false;
        title = title;
        start_index = 0;
        selected_index = 0;
        entries = entries;
        total = total;
        load_entry = load_entry;
        filter = filter;
        draw = draw;
        select = select;
        action = action;
        cleanup = cleanup;
        loading = loading;
    }
    start_list_command_mode(initial_value);
}

filter_list(string filter) {
    list.filter(filter);
    list = {
        start_index = 0;
        selected_index = 0;
    }
}

enter_list_browse_mode() {
    list.browsing = true;
}

bool draw_list() {
    if !list.displaying || !is_font_ready(settings.font_size) return false;

    draw_divider(true);

    draw_list_title();

    draw_list_entries();

    draw_selected_entry();

    draw_command(!list.browsing);

    return true;
}

bool handle_list_press(PressState state, KeyCode code, ModCode mod, string char) {
    if !list.displaying return false;

    if code == KeyCode.Enter {
        select_list_entry();
    }
    else if !list.browsing {
        return false;
    }

    switch code {
        case KeyCode.Tab; {
            if list.action != null && selected_entry.key >= 0 {
                list.action(selected_entry.key);
            }
        }
        case KeyCode.Up; {
            change_list_select(1);
        }
        case KeyCode.Down; {
            change_list_select(-1);
        }
    }

    handle_keybind_event(code, mod, true);
    return true;
}

bool exit_list_mode() {
    if !list.displaying return false;

    list = {
        displaying = false;
        browsing = false;
    }

    reset_selected_entry();

    exit_command_mode();
    if list.cleanup != null
        list.cleanup();

    return true;
}

select_list_entry() {
    if !list.displaying return;

    if list.select != null && selected_entry.key >= 0 {
        list.select(selected_entry.key);

        exit_list_mode();
    }
}

bool change_list_select(int change) {
    if !list.displaying || !list.browsing return false;

    new_index := list.selected_index + change;

    entries := list.entries();
    if new_index >= entries.length {
        new_index = 0;
        list.start_index = 0;
    }
    else if new_index < 0 {
        if entries.length {
            new_index = entries.length - 1;
            list.start_index = entries.length - (entries.length % global_font_config.max_lines_without_bottom_window);
        }
        else {
            new_index = 0;
            list.start_index = 0;
        }
    }
    else if new_index < list.start_index {
        list.start_index = new_index;
    }
    else if new_index >= list.start_index + global_font_config.max_lines_without_bottom_window {
        list.start_index = new_index - global_font_config.max_lines_without_bottom_window + 1;
    }

    list.selected_index = new_index;
    return true;
}

bool change_list_cursor(bool append, bool boundary) {
    if !list.displaying || !list.browsing return false;

    move_command_cursor(append, boundary);
    list.browsing = false;
    return true;
}

bool change_selected_entry_start_line(int change) {
    if !list.displaying return false;

    if selected_entry.buffer {
        lock_buffer_read(selected_entry.buffer);
        if !selected_entry.buffer.closed && selected_entry.buffer.line_count > 0 {
            selected_entry.start_line = clamp(selected_entry.start_line + change, 0, selected_entry.buffer.line_count - 1);
        }
        unlock_buffer_read(selected_entry.buffer);
    }

    return true;
}

struct ListEntry {
    key: u32;
    name: string;
    directory: Directory*;
    value1: int;
    value2: int;
    value3: string;
}

struct SelectedEntryRequest {
    key: int;
    request_id: u64;
}

struct SelectedEntry {
    key := -1;
    request_id: u64;
    buffer: Buffer*;
    can_free_buffer: bool;
    start_line: int;
    selected_line: int;
}

set_pending_selected_entry(u64 request_id, Buffer* buffer, bool can_free_buffer, int start_line = 0, int selected_line = -1) {
    if request_id == selected_entry_request_id {
        entry := new<SelectedEntry>();
        *entry = {
            request_id = request_id;
            buffer = buffer;
            can_free_buffer = can_free_buffer;
            start_line = start_line;
            selected_line = selected_line;
        }

        previous := exchange_pending_selected_entry(entry);
        free_pending_selected_entry(previous);
    }
    else if can_free_buffer {
        free_buffer(buffer);
    }

    trigger_window_update();
}

#private

draw_list_title() {
    initial_y := 1.0 - global_font_config.first_line_offset;

    info_quad: QuadInstanceData = {
        color = appearance.current_line_color;
        position = {
            x = 0.0;
            y = initial_y - global_font_config.max_lines_without_bottom_window * global_font_config.line_height + global_font_config.block_y_offset;
            z = 0.2;
        }
        flags = QuadFlags.Solid;
        width = 2.0;
        height = global_font_config.line_height;
    }

    draw_quad(&info_quad, 1);

    y := initial_y - global_font_config.line_height * global_font_config.max_lines_without_bottom_window;
    render_text(list.title, settings.font_size, 0.0, y, appearance.font_color, vec4(), TextAlignment.Center);
}

draw_list_entries() {
    if list.entries == null return;

    initial_y := 1.0 - global_font_config.first_line_offset - global_font_config.max_lines_without_bottom_window * global_font_config.line_height;

    entries := list.entries();
    total_entries := list.total();

    x := -1.0 + global_font_config.quad_advance * 2;
    if total_entries == 0 {
        x = render_text("0 / 0 Results", settings.font_size, x, initial_y, appearance.font_color, vec4());
    }
    else {
        x = render_text(settings.font_size, x, initial_y, appearance.font_color, vec4(), "% / % Results", entries.length, total_entries);
    }

    if list.loading != null && *list.loading {
        render_text(" - Loading...", settings.font_size, x, initial_y, appearance.font_color, vec4());
    }

    x = -1.0 + global_font_config.quad_advance * 2;
    initial_y += global_font_config.line_height;

    if entries.length == 0 {
        reset_selected_entry();
        return;
    }

    list.selected_index = clamp(list.selected_index, 0, entries.length - 1);
    if entries[list.selected_index].key != selected_entry.key {
        request_id := reset_selected_entry(entries[list.selected_index].key);

        if list.load_entry != null {
            request := new<SelectedEntryRequest>();
            request.key = selected_entry.key;
            request.request_id = request_id;

            load_entry_data: JobData;
            load_entry_data.pointer = request;
            queue_work(list.load_entry, load_entry_data);
        }
    }

    entries_to_display: int;
    if entries.length > global_font_config.max_lines_without_bottom_window {
        entries_to_display = clamp(entries.length - list.start_index, 0, global_font_config.max_lines_without_bottom_window);
    }
    else {
        entries_to_display = entries.length;
    }
    max_chars_per_line := global_font_config.max_chars_per_line - 4;

    each i in entries_to_display {
        index := i + list.start_index;
        if index >= entries.length break;
        entry := entries[index];

        y := initial_y + global_font_config.line_height * i;
        if index == list.selected_index {
            draw_line_background(-1.0, y, 0.0);
        }

        if list.draw != null {
            list.draw(entry, x, y, max_chars_per_line);
        }
        else {
            if entry.name.length > max_chars_per_line {
                entry.name.length = max_chars_per_line;
            }

            render_text(entry.name, settings.font_size, x, y, appearance.font_color, vec4());
        }
    }
}

draw_selected_entry() {
    apply_pending_selected_entry();
    if selected_entry.buffer == null return;

    lock_buffer_read(selected_entry.buffer);
    defer unlock_buffer_read(selected_entry.buffer);
    if selected_entry.buffer.closed || selected_entry.buffer.line_count == 0 return;

    available_lines_to_render := global_font_config.max_lines_without_bottom_window;
    start_line: u32 = clamp(selected_entry.start_line, 0, selected_entry.buffer.line_count - 1);
    line := get_buffer_line(selected_entry.buffer, start_line);
    line_number: u32 = start_line + 1;

    y := 1.0 - global_font_config.first_line_offset;

    render_line_state := init_render_line_state(selected_entry.buffer);
    if start_line > 0 {
        prepare_render_at_line(selected_entry.buffer, &render_line_state, start_line, line);
    }

    while line != null && available_lines_to_render > 0 {
        lines := render_line(&render_line_state, line, 0.0, y, 1.0, line_number, available_lines_to_render, global_font_config.max_chars_per_line, selected_entry.selected_line);
        y -= global_font_config.line_height * lines;
        available_lines_to_render -= lines;

        line = line.next;
        line_number++;
    }
}

struct ListData {
    displaying := false;
    browsing := false;
    title: string;
    start_index: int;
    selected_index: int;
    entries: ListEntries;
    total: ListTotal;
    load_entry: Callback;
    filter: ListFilter;
    draw: ListDrawEntry;
    select: ListEntrySelect;
    action: ListEntryAction;
    cleanup: ListCleanup;
    loading: bool*;
}

interface Array<ListEntry> ListEntries()
interface int ListTotal()
interface ListFilter(string filter)
interface ListDrawEntry(ListEntry entry, float x, float y, u32 max_chars_per_line)
interface ListEntrySelect(int key)
interface ListEntryAction(int key)
interface ListCleanup()

SelectedEntry* exchange_pending_selected_entry(SelectedEntry* new_entry) {
    while true {
        current := pending_selected_entry;
        if compare_exchange(&pending_selected_entry, new_entry, current) == current {
            return current;
        }
    }

    return null;
}

free_pending_selected_entry(SelectedEntry* entry) {
    if entry == null return;
    if entry.can_free_buffer {
        free_buffer(entry.buffer);
    }
    free_allocation(entry);
}

u64 reset_selected_entry(int key = -1) {
    request_id := selected_entry_request_id + 1;
    compare_exchange(&selected_entry_request_id, request_id, request_id - 1);

    previous := exchange_pending_selected_entry(null);
    free_pending_selected_entry(previous);

    if selected_entry.can_free_buffer {
        free_buffer(selected_entry.buffer);
    }
    selected_entry = {
        key = key;
        request_id = request_id;
        buffer = null;
        can_free_buffer = false;
        start_line = 0;
        selected_line = -1;
    }

    return request_id;
}

apply_pending_selected_entry() {
    pending := exchange_pending_selected_entry(null);
    if pending {
        if pending.request_id == selected_entry_request_id {
            if selected_entry.can_free_buffer {
                free_buffer(selected_entry.buffer);
            }
            selected_entry = {
                buffer = pending.buffer;
                can_free_buffer = pending.can_free_buffer;
                start_line = pending.start_line;
                selected_line = pending.selected_line;
            }
            free_allocation(pending);
        }
        else {
            free_pending_selected_entry(pending);
        }
    }
}

list: ListData;
selected_entry: SelectedEntry;

pending_selected_entry: SelectedEntry*;
selected_entry_request_id: u64;
