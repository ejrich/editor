init_search() {
    create_semaphore(&search_result_mutex, initial_value = 1);
}

open_files_list() {
    file_entries.length = 0;
    filtered_file_entries.length = 0;
    if !string_is_empty(current_file_filter) {
        free_allocation(current_file_filter.data);
        current_file_filter = empty_string;
    }
    if !string_is_empty(applied_file_filter) {
        free_allocation(applied_file_filter.data);
        applied_file_filter = empty_string;
    }
    has_applied_file_filter = false;

    files_loaded_pending = false;
    loading_files = true;
    queue_work(load_files);

    start_list_mode("Find Files", get_files, get_total_files, get_file, change_file_filter, draw_file_entry, open_file_to_buffer, cleanup = cleanup_files, loading = &loading_files);
}

open_search_list(string initial_search = empty_string) {
    change_search_filter(empty_string);
    start_list_mode("Search", get_search_results, get_total_search_results, get_file_at_line, change_search_filter, draw_search_result, open_file_at_line, cleanup = cleanup_search, initial_value = initial_search, loading = &running_search);
}

struct Directory {
    parent: Directory*;
    name: string;
    sub_directories: Array<Directory*>;
}

free_directory(Directory* directory) {
    each sub_directory in directory.sub_directories {
        free_directory(sub_directory);
    }

    if directory.sub_directories.length {
        free_allocation(directory.sub_directories.data);
        directory.sub_directories.length = 0;
    }

    directory.parent = null;

    free_allocation(directory.name.data);
    free_allocation(directory);
}

Array<string> find_files(Workspace* workspace, string filter, u32 max) {
    files: Array<string>;

    find_files(workspace, &files, filter, workspace.directory, empty_string, max);

    return files;
}

Array<SearchResult> search_for_text(Workspace* workspace, string filter, string query, u32 max) {
    results: Array<SearchResult>;

    search_for_text(workspace, &results, filter, query, workspace.directory, empty_string, max);

    return results;
}

#if os == OS.Linux {
    struct DirectoryIterator {
        fd: int;
        buffer: CArray<u8>[5600];
        bytes: int;
        position: int;
    }
}
#if os == OS.Windows {
    struct DirectoryIterator {
        find_data: WIN32_FIND_DATAA;
        find_handle: Handle*;
        first := true;
    }
}

bool start_directory_search(DirectoryIterator* iterator, string path, bool use_path_wildcard = true) {
    success: bool;

    #if os == OS.Linux {
        open_flags := OpenFlags.O_RDONLY | OpenFlags.O_NONBLOCK | OpenFlags.O_DIRECTORY | OpenFlags.O_LARGEFILE | OpenFlags.O_CLOEXEC;
        iterator.fd = open(path.data, open_flags, FileMode.S_RWALL);

        success = iterator.fd >= 0;
    }
    #if os == OS.Windows {
        if use_path_wildcard {
            wildcard := "/*"; #const
            path_with_wildcard: Array<u8>[path.length + wildcard.length + 1];
            memory_copy(path_with_wildcard.data, path.data, path.length);
            memory_copy(path_with_wildcard.data + path.length, wildcard.data, wildcard.length);
            path_with_wildcard[path.length + wildcard.length] = 0;

            iterator.find_handle = FindFirstFileA(path_with_wildcard.data, &iterator.find_data);
        }
        else {
            iterator.find_handle = FindFirstFileA(path.data, &iterator.find_data);
        }

        success = cast(s64, iterator.find_handle) != -1;
    }

    return success;
}

bool get_next_directory_entry(DirectoryIterator* iterator, string* name, bool* is_directory) {
    success: bool;

    #if os == OS.Linux {
        while !success {
            if iterator.position >= iterator.bytes {
                iterator.bytes = getdents64(iterator.fd, cast(Dirent*, &iterator.buffer), iterator.buffer.length);
                iterator.position = 0;
            }

            if iterator.bytes <= 0 break;

            while !success && iterator.position < iterator.bytes {
                dirent := cast(Dirent*, &iterator.buffer + iterator.position);
                *name = convert_c_string(&dirent.d_name);

                if dirent.d_type == DirentType.DT_REG {
                    *is_directory = false;
                    success = true;
                }
                if dirent.d_type == DirentType.DT_DIR {
                    *is_directory = true;
                    success = true;
                }

                iterator.position += dirent.d_reclen;
            }
        }
    }
    #if os == OS.Windows {
        if iterator.first || FindNextFileA(iterator.find_handle, &iterator.find_data) {
            success = true;
            iterator.first = false;
            *name = convert_c_string(&iterator.find_data.cFileName);
            *is_directory = (iterator.find_data.dwFileAttributes & FileAttribute.FILE_ATTRIBUTE_DIRECTORY) == FileAttribute.FILE_ATTRIBUTE_DIRECTORY;
        }
    }

    return success;
}

finish_directory_search(DirectoryIterator* iterator) {
    #if os == OS.Linux {
        close(iterator.fd);
    }
    #if os == OS.Windows {
        FindClose(iterator.find_handle);
    }
}


#private


find_files(Workspace* workspace, Array<string>* files, string filter, string path, string display_path, u32 max) {
    iterator: DirectoryIterator;

    if !start_directory_search(&iterator, path) {
        return;
    }

    name: string;
    is_directory: bool;

    while files.length < max && get_next_directory_entry(&iterator, &name, &is_directory) {
        if is_directory {
            if ignore_directory(name, workspace) continue;

            sub_path := temp_string(path, "/", name);
            sub_display_path := name;
            if !string_is_empty(display_path) {
                sub_display_path = temp_string(display_path, "/", name);
            }

            find_files(workspace, files, filter, sub_path, sub_display_path, max);
        }
        else if !ignore_file(name, workspace) {
            file_path := name;
            if !string_is_empty(display_path) {
                file_path = temp_string(display_path, "/", name);
            }

            if string_contains(file_path, filter, false) {
                allocate_strings(&file_path);
                array_insert(files, file_path, allocate, reallocate);
            }
        }
    }

    finish_directory_search(&iterator);
}

search_for_text(Workspace* workspace, Array<SearchResult>* results, string filter, string query, string path, string display_path, u32 max) {
    iterator: DirectoryIterator;

    if !start_directory_search(&iterator, path) {
        return;
    }

    name: string;
    is_directory: bool;

    while results.length < max && get_next_directory_entry(&iterator, &name, &is_directory) {
        if is_directory {
            if ignore_directory(name, workspace) continue;

            sub_path := temp_string(path, "/", name);
            sub_display_path := name;
            if !string_is_empty(display_path) {
                sub_display_path = temp_string(display_path, "/", name);
            }

            search_for_text(workspace, results, filter, query, sub_path, sub_display_path, max);
        }
        else if !ignore_file(name, workspace) {
            file_path := name;
            if !string_is_empty(display_path) {
                file_path = temp_string(display_path, "/", name);
            }

            if string_is_empty(filter) || string_contains(file_path, filter, false) {
                absolute_file_path := temp_string(path, "/", name);
                search_file_for_text(workspace, results, absolute_file_path, file_path, query, max);
            }
        }
    }

    finish_directory_search(&iterator);
}

search_file_for_text(Workspace* workspace, Array<SearchResult>* results, string path, string relative_path, string query, u32 max) {
    if results.length >= max || query.length == 0 return;

    // Try to search in an open buffer
    existing_buffer := find_workspace_buffer(workspace, relative_path);

    line_number, column := 1;
    skip_until_next_line := false;
    found_match := false;

    query_has_newline := simd_find_byte(query.data, cast(u64, query.length), '\n') >= 0;

    if existing_buffer {
        lock_buffer_read(existing_buffer);
        if !existing_buffer.closed {
            line := existing_buffer.lines;
            while results.length < max && line != null {
                if !query_has_newline && line.child == null {
                    found_offset := simd_find_substring(line.data.data, cast(u64, line.length), query.data, cast(u64, query.length));
                    if found_offset >= 0 {
                        result: SearchResult = {
                            file = copy_string(relative_path);
                            line = line_number;
                            column = cast(int, found_offset) + 1;
                        }

                        array_insert(results, result, allocate, reallocate);
                    }
                }
                else {
                    line_cursor := init_line_char_cursor(line);
                    each i in line.length {
                        if results.length >= max break;

                        char := get_char_at(&line_cursor, line, i);
                        if char == query[0] {
                            current_line := line;
                            match_cursor := line_cursor;
                            match := true;
                            query_index := 1;
                            line_index := i + 1;
                            while query_index < query.length {
                                query_char := query[query_index];

                                if line_index >= current_line.length {
                                    if query_char == '\n' && current_line.next != null {
                                        current_line = current_line.next;
                                        match_cursor = init_line_char_cursor(current_line);
                                        line_index = 0;
                                        query_index++;
                                    }
                                    else {
                                        match = false;
                                        break;
                                    }
                                }
                                else {
                                    test_char := get_char_at(&match_cursor, current_line, line_index);
                                    if test_char != query_char {
                                        match = false;
                                        break;
                                    }
                                    else {
                                        query_index++;
                                        line_index++;
                                    }
                                }
                            }

                            if match && query_index == query.length {
                                result: SearchResult = {
                                    file = copy_string(relative_path);
                                    line = line_number;
                                    column = i + 1;
                                }

                                array_insert(results, result, allocate, reallocate);
                                break;
                            }
                        }
                    }
                }

                line = line.next;
                line_number++;
            }

            unlock_buffer_read(existing_buffer);
            return;
        }
        unlock_buffer_read(existing_buffer);
    }

    // Otherwise read the file and search
    success, file_handle := open_file(path);
    if !success return;
    defer close_file(file_handle);

    if is_file_binary(file_handle) return;

    found, file := read_file(file_handle, allocate);
    if !found return;

    defer free_allocation(file.data);

    file_length := cast(u64, file.length);
    query_length := cast(u64, query.length);
    first_char := query[0];
    counted_until: u64 = 0;
    index: u64 = 0;

    while index < file_length && results.length < max {
        match_index: u64;
        if !query_has_newline {
            found_offset := simd_find_substring(file.data + index, file_length - index, query.data, query_length);
            if found_offset < 0 break;
            match_index = index + cast(u64, found_offset);
        }
        else {
            found_offset := simd_find_byte(file.data + index, file_length - index, first_char);
            if found_offset < 0 break;
            match_index = index + cast(u64, found_offset);

            if file_length - match_index < query_length break;

            match := true;
            query_index: u64 = 1;
            file_index := match_index + 1;
            while query_index < query_length && file_index < file_length {
                test_char := file[file_index];
                query_char := query[query_index];
                if test_char == '\r' {
                    file_index++;
                }
                else if test_char != query_char {
                    match = false;
                    break;
                }
                else {
                    query_index++;
                    file_index++;
                }
            }

            if !match || query_index != query_length {
                index = match_index + 1;
                continue;
            }
        }

        line_number += cast(int, simd_count_byte(file.data + counted_until, match_index - counted_until, '\n'));
        counted_until = match_index;

        previous_newline := simd_find_byte_reverse(file.data, match_index, '\n');
        line_start: u64 = 0;
        if previous_newline >= 0 {
            line_start = cast(u64, previous_newline) + 1;
        }

        result: SearchResult = {
            file = copy_string(relative_path);
            line = line_number;
            column = cast(int, match_index - line_start + 1);
        }

        array_insert(results, result, allocate, reallocate);

        next_newline := simd_find_byte(file.data + match_index, file_length - match_index, '\n');
        if next_newline < 0 break;

        index = match_index + cast(u64, next_newline) + 1;
        line_number++;
        counted_until = index;
    }
}

Directory* get_or_create_directory(string name, Directory* parent_directory, Array<Directory*>* sub_directories) {
    low: s64 = 0;
    high: s64 = sub_directories.length;
    while low < high {
        middle := low + (high - low) / 2;
        comparison := string_compare(sub_directories.data[middle].name, name);
        if comparison == 0 {
            return sub_directories.data[middle];
        }
        else if comparison < 0 {
            low = middle + 1;
        }
        else {
            high = middle;
        }
    }

    allocate_strings(&name);
    directory := new<Directory>();
    directory.parent = parent_directory;
    directory.name = name;
    directory.sub_directories.length = 0;
    directory.sub_directories.data = null;

    array_insert(sub_directories, directory, allocate, reallocate);
    insert_index := sub_directories.length - 1;
    while insert_index > low {
        sub_directories.data[insert_index] = sub_directories.data[insert_index - 1];
        insert_index--;
    }
    sub_directories.data[low] = directory;

    return directory;
}

string get_full_path(string file, Directory* directory) #inline {
    if directory == null {
        return file;
    }

    path_length := file.length;
    dir := directory;
    while dir {
        path_length += dir.name.length + 1;
        dir = dir.parent;
    }

    path_data: Array<u8>[path_length];
    cursor := path_length - file.length;
    memory_copy(path_data.data + cursor, file.data, file.length);

    dir = directory;
    while dir {
        path_data[--cursor] = '/';
        cursor -= dir.name.length;
        memory_copy(path_data.data + cursor, dir.name.data, dir.name.length);
        dir = dir.parent;
    }

    path: string = { length = path_length; data = path_data.data; }
    return path;
}

// File finder functions
load_files(int thread, JobData data) {
    defer {
        loading_files = false;
        cancel_loading_files = false;
        trigger_window_update();
    }

    file_entries.length = 0;

    workspace := get_workspace();
    load_directory(workspace, workspace.directory, null, &workspace.sub_directories);

    if cancel_loading_files return;

    files_loaded_pending = true;
}

load_directory(Workspace* workspace, string path, Directory* parent_directory, Array<Directory*>* sub_directories) {
    iterator: DirectoryIterator;
    if !start_directory_search(&iterator, path) {
        return;
    }

    pending_directories: Array<Directory*>;
    pending_directories.data = null;
    defer if pending_directories.length free_allocation(pending_directories.data);

    name: string;
    is_directory: bool;
    max_name_length: u64 = 0;

    while !cancel_loading_files && get_next_directory_entry(&iterator, &name, &is_directory) {
        if is_directory {
            if ignore_directory(name, workspace) continue;
            sub_directory := get_or_create_directory(name, parent_directory, sub_directories);
            if sub_directory.name.length > max_name_length {
                max_name_length = sub_directory.name.length;
            }
            array_insert(&pending_directories, sub_directory, allocate, reallocate);
        }
        else if !ignore_file(name, workspace) {
            add_file_entry(name, parent_directory);
        }
    }

    finish_directory_search(&iterator);
    trigger_window_update();

    if pending_directories.length {
        sub_path_buffer: Array<u8>[path.length + 1 + max_name_length + 1];
        memory_copy(sub_path_buffer.data, path.data, path.length);
        sub_path_buffer[path.length] = '/';

        each sub_directory in pending_directories {
            if cancel_loading_files break;

            sub_path_length := path.length + 1 + sub_directory.name.length;
            memory_copy(sub_path_buffer.data + path.length + 1, sub_directory.name.data, sub_directory.name.length);
            sub_path_buffer[sub_path_length] = 0;

            sub_path: string = { length = sub_path_length; data = sub_path_buffer.data; }
            load_directory(workspace, sub_path, sub_directory, &sub_directory.sub_directories);
        }
    }
}

directories_to_ignore: Array<string> = [".", "..", ".git", "bin", "obj"]

bool ignore_directory(string target, Workspace* workspace) {
    if binary_search(directories_to_ignore, target, string_compare) >= 0 {
        return true;
    }

    if workspace.excluded_directories.length > 0 && binary_search(workspace.excluded_directories, target, string_compare) >= 0 {
        return true;
    }

    return false;
}

Array<ListEntry> get_files() {
    if files_loaded_pending && !loading_files {
        files_loaded_pending = false;
        has_applied_file_filter = false;
        apply_file_filter(current_file_filter);
    }

    return filtered_file_entries;
}

int get_total_files() {
    return file_entries.length;
}

get_file(int thread, JobData data) {
    request := cast(SelectedEntryRequest*, data.pointer);
    defer free_allocation(request);

    key := request.key;
    if key < 0 || key >= file_entries.length return;
    file_entry := file_entries[key];

    file := get_full_path(file_entry.name, file_entry.directory);

    workspace := get_workspace();
    existing_buffer := find_workspace_buffer(workspace, file);
    if existing_buffer {
        set_pending_selected_entry(request.request_id, existing_buffer, false);
        return;
    }

    file_buffer := read_file_into_buffer(file);
    if file_buffer {
        set_pending_selected_entry(request.request_id, file_buffer, true);
    }
}

Buffer* read_file_into_buffer(string file_path) {
    success, file := open_file(file_path);
    if !success return null;

    buffer := new<Buffer>();
    buffer.read_only = true;
    buffer.line_count = 1;
    buffer.line_count_digits = 1;
    buffer.lines = allocate_line();
    buffer.last_line = buffer.lines;
    buffer.syntax = get_syntax_for_file(file_path);

    if is_file_binary(file) {
        add_text_to_end_of_buffer(buffer, "======== Binary File ========", false);
    }
    else if move_to_start_of_file(file) {
        length: int;
        buf: CArray<u8>[16384];
        while true {
            success, length = read_file_into_buffer(file, &buf, buf.length);
            if !success || length <= 0 break;

            text: string = { length = length; data = &buf; }
            add_text_to_end_of_buffer(buffer, text, false);
        }
    }

    close_file(file);

    return buffer;
}

change_file_filter(string filter) {
    if !string_is_empty(current_file_filter) {
        free_allocation(current_file_filter.data);
    }
    current_file_filter = copy_string(filter);

    if loading_files {
        filtered_file_entries.length = 0;
        return;
    }

    apply_file_filter(current_file_filter);
}

apply_file_filter(string filter) {
    if filtered_file_entries_allocated < file_entries_allocated {
        filtered_file_entries_allocated = file_entries_allocated;

        free_allocation(filtered_file_entries.data);
        filtered_file_entries.data = allocate(size_of(ListEntry) * filtered_file_entries_allocated);
        has_applied_file_filter = false;
    }

    if string_is_empty(filter) {
        filtered_file_entries.length = file_entries.length;
        each file, i in file_entries {
            filtered_file_entries[i] = file;
        }

        if !string_is_empty(applied_file_filter) {
            free_allocation(applied_file_filter.data);
            applied_file_filter = empty_string;
        }
        has_applied_file_filter = true;
    }
    else {
        lower_filter_buffer: Array<u8>[filter.length];
        each i in filter.length {
            lower_filter_buffer[i] = to_lowercase(filter[i]);
        }
        lower_filter: string = { length = filter.length; data = lower_filter_buffer.data; }

        can_narrow := has_applied_file_filter && (
            string_is_empty(applied_file_filter) ||
            (lower_filter.length >= applied_file_filter.length &&
                simd_find_substring(lower_filter.data, cast(u64, lower_filter.length), applied_file_filter.data, cast(u64, applied_file_filter.length)) >= 0)
        );

        if can_narrow {
            write_index: s64 = 0;
            each file in filtered_file_entries {
                if file_path_contains_lower(file.name, file.directory, lower_filter) {
                    filtered_file_entries[write_index++] = file;
                }
            }
            filtered_file_entries.length = write_index;
        }
        else {
            filtered_file_entries.length = 0;
            each file in file_entries {
                if file_path_contains_lower(file.name, file.directory, lower_filter) {
                    filtered_file_entries[filtered_file_entries.length++] = file;
                }
            }
        }

        if !string_is_empty(applied_file_filter) {
            free_allocation(applied_file_filter.data);
        }
        applied_file_filter = copy_string(lower_filter);
        has_applied_file_filter = true;
    }
}

bool file_path_contains_lower(string file, Directory* directory, string lower_filter) {
    file_path := get_full_path(file, directory);
    if lower_filter.length > file_path.length return false;

    return simd_find_substring_case_insensitive(file_path.data, cast(u64, file_path.length), lower_filter.data, cast(u64, lower_filter.length)) >= 0;
}

draw_file_entry(ListEntry entry, float x, float y, u32 max_chars_per_line) {
    if entry.directory {
        draw_directory(entry.directory, &x, &y, &max_chars_per_line);
    }

    if entry.name.length > max_chars_per_line {
        entry.name.length = max_chars_per_line;
    }

    render_text(entry.name, settings.font_size, x, y, appearance.font_color, vec4());
}

draw_directory(Directory* directory, float* x, float* y, u32* max_chars_per_line) {
    if directory.parent {
        draw_directory(directory.parent, x, y, max_chars_per_line);
    }

    path := temp_string(directory.name, "/");
    if path.length > *max_chars_per_line {
        path.length = *max_chars_per_line;
    }

    *x = render_text(path, settings.font_size, *x, *y, appearance.font_color, vec4());
    *max_chars_per_line = *max_chars_per_line - path.length;
}

cleanup_files() {
    if loading_files {
        cancel_loading_files = true;
    }

    spins: u32 = 0;
    while loading_files {
        spin_backoff(&spins);
    }

    file_entries.length = 0;
    if !string_is_empty(applied_file_filter) {
        free_allocation(applied_file_filter.data);
        applied_file_filter = empty_string;
    }
    has_applied_file_filter = false;
    reset_search_results_strings();
}

open_file_to_buffer(int key) {
    file_entry := file_entries[key];
    file := get_full_path(file_entry.name, file_entry.directory);
    open_file_buffer(file, true);
}

loading_files: bool;
cancel_loading_files: bool;
files_loaded_pending: bool;
current_file_filter: string;
applied_file_filter: string;
has_applied_file_filter: bool;

file_entries: Array<ListEntry>;
filtered_file_entries: Array<ListEntry>;

file_entries_allocated := 0;
filtered_file_entries_allocated := 0;
file_entries_initial_size := 256; #const

// Search functions
Array<ListEntry> get_search_results() {
    semaphore_wait(&search_result_mutex);
    if search_results.length > displayed_search_results.length {
        if search_results_allocated > displayed_search_results_allocated {
            displayed_search_results_allocated = search_results_allocated;
            new_data := allocate(displayed_search_results_allocated * size_of(ListEntry));
            if displayed_search_results.length {
                memory_copy(new_data, displayed_search_results.data, displayed_search_results.length * size_of(ListEntry));
            }
            free_allocation(displayed_search_results.data);
            displayed_search_results.data = new_data;
        }

        new_count := search_results.length - displayed_search_results.length;
        memory_copy(displayed_search_results.data + displayed_search_results.length, search_results.data + displayed_search_results.length, new_count * size_of(ListEntry));
        displayed_search_results.length = search_results.length;
    }
    semaphore_release(&search_result_mutex);

    return displayed_search_results;
}

int get_total_search_results() {
    return displayed_search_results.length;
}

get_file_at_line(int thread, JobData data) {
    request := cast(SelectedEntryRequest*, data.pointer);
    defer free_allocation(request);

    key := request.key;
    semaphore_wait(&search_result_mutex);
    if key < 0 || key >= search_results.length {
        semaphore_release(&search_result_mutex);
        return;
    }
    search_result := search_results[key];
    semaphore_release(&search_result_mutex);

    file := get_full_path(search_result.name, search_result.directory);
    line := search_result.value1 - 1;
    start_line_adjust := global_font_config.max_lines_without_bottom_window / 2;

    workspace := get_workspace();
    existing_buffer := find_workspace_buffer(workspace, file);
    if existing_buffer {
        lock_buffer_read(existing_buffer);
        is_closed := existing_buffer.closed;
        line_count := existing_buffer.line_count;
        unlock_buffer_read(existing_buffer);
        if !is_closed {
            set_pending_selected_entry(request.request_id, existing_buffer, false, clamp(line - start_line_adjust, 0, line_count), line);
            return;
        }
    }

    file_buffer := read_file_into_buffer(file);
    if file_buffer {
        set_pending_selected_entry(request.request_id, file_buffer, true, clamp(line - start_line_adjust, 0, file_buffer.line_count), line);
    }
}

change_search_filter(string filter) {
    cancel_current_search();

    semaphore_wait(&search_result_mutex);
    search_results.length = 0;
    semaphore_release(&search_result_mutex);

    displayed_search_results.length = 0;
    reset_search_results_strings();

    if !string_is_empty(filter) {
        data: JobData;
        data.string = copy_string(filter);
        running_search = true;
        queue_work(search_text_in_files, data);
    }
}

draw_search_result(ListEntry entry, float x, float y, u32 max_chars_per_line) {
    if entry.directory {
        draw_directory(entry.directory, &x, &y, &max_chars_per_line);
    }

    if entry.name.length > max_chars_per_line {
        entry.name.length = max_chars_per_line;
    }

    x = render_text(entry.name, settings.font_size, x, y, appearance.font_color, vec4());
    max_chars_per_line -= entry.name.length;

    if max_chars_per_line {
        prev_x := x;
        x = render_text(settings.font_size, x, y, appearance.font_color, vec4(), ":%:%:", entry.value1, entry.value2);

        max_chars_per_line -= cast(u32, (x - prev_x) / global_font_config.quad_advance);

        if entry.value3.length > max_chars_per_line {
            entry.value3.length = max_chars_per_line;
        }

        render_text(entry.value3, settings.font_size, x, y, appearance.font_color, vec4());
    }
}

open_file_at_line(int key) {
    if key < 0 || key >= displayed_search_results.length return;
    search_result := displayed_search_results[key];
    file := get_full_path(search_result.name, search_result.directory);
    buffer_window := open_file_buffer(file, true);
    buffer_window.line = search_result.value1 - 1;
    buffer_window.cursor = search_result.value2 - 1;
    buffer := get_buffer_from_window(buffer_window);
    scroll_to_position(ScrollTo.Middle, buffer_window, buffer);
}

cleanup_search() {
    cancel_current_search();

    if search_results_cache.length {
        search_results_cache.length = 0;
        free_allocation(search_results_cache.data);
    }

    if search_results_cache_filter.length {
        search_results_cache_filter.length = 0;
    }

    free_allocation(search_results_cache_string_pointer);
    search_results_cache_string_pointer = null;
}

cancel_current_search() {
    if running_search {
        cancel_search = true;
        spins: u32 = 0;
        while running_search {
            spin_backoff(&spins);
        }
    }
}

search_results: Array<ListEntry>;
displayed_search_results: Array<ListEntry>;
search_filter: string;
searches_in_progress: u32;
search_result_mutex: Semaphore;

struct SearchResultCacheFile {
    file: string;
    directory: Directory*;
}

pending_search_results_cache: Array<SearchResultCacheFile>;
search_results_cache: Array<SearchResultCacheFile>;
search_results_cache_filter: string;
search_results_cache_string_pointer: void*;

search_results_allocated := 0;
displayed_search_results_allocated := 0;
search_results_initial_size := 256; #const
max_search_results := 5000; #const

running_search := false;
cancel_search := false;

search_text_in_files(int thread, JobData data) {
    searches_in_progress = 0;

    defer {
        free_allocation(data.string.data);
        cancel_search = false;
        running_search = false;
    }

    if cancel_search return;

    search_filter = { length = 0; data = allocate(data.string.length); }
    defer {
        search_filter.length = 0;
        free_allocation(search_filter.data);
    }

    escape := false;
    each i in data.string.length {
        char := data.string[i];
        if escape {
            escaped_char: u8;
            switch char {
                case 'n';  escaped_char = '\n';
                case 't';  escaped_char = '\t';
                case '\\'; escaped_char = '\\';
                case '/';  escaped_char = '/';
                default; {
                    search_filter[search_filter.length++] = '\\';
                    escaped_char = char;
                }
            }
            search_filter[search_filter.length++] = escaped_char;
            escape = false;
        }
        else if char == '\\' {
            escape = true;
        }
        else {
            search_filter[search_filter.length++] = char;
        }
    }
    if escape {
        search_filter[search_filter.length++] = '\\';
    }

    workspace := get_workspace();
    if search_results_cache_filter.length > 0 && starts_with(search_filter, search_results_cache_filter) {
        each cache_file in search_results_cache {
            if cancel_search break;

            file_path := get_full_path(cache_file.file, cache_file.directory);
            atomic_increment(&searches_in_progress);
            search_file(cache_file.file, cache_file.directory);
        }
    }
    else {
        search_directory(workspace, workspace.directory, null, &workspace.sub_directories);
    }

    spins: u32 = 0;
    while searches_in_progress {
        spin_backoff(&spins);
    }

    if !cancel_search && search_results.length < max_search_results {
        old_cache := search_results_cache;
        old_string_pointer := search_results_cache_string_pointer;

        strings: Array<string*>[pending_search_results_cache.length + 1];
        filter := search_filter;
        strings[0] = &filter;

        each i in pending_search_results_cache.length {
            strings[i + 1] = &pending_search_results_cache[i].file;
        }

        search_results_cache_string_pointer = allocate_strings(strings);
        search_results_cache_filter = filter;
        search_results_cache = pending_search_results_cache;

        pending_search_results_cache.length = 0;
        pending_search_results_cache.data = null;

        free_allocation(old_string_pointer);
        if old_cache.length {
            free_allocation(old_cache.data);
        }
    }
    else if pending_search_results_cache.length {
        pending_search_results_cache.length = 0;
        free_allocation(pending_search_results_cache.data);
    }
}

search_directory(Workspace* workspace, string path, Directory* parent_directory, Array<Directory*>* sub_directories) {
    iterator: DirectoryIterator;
    if !start_directory_search(&iterator, path) {
        return;
    }

    pending_directories: Array<Directory*>;
    pending_directories.data = null;
    defer if pending_directories.length free_allocation(pending_directories.data);

    name: string;
    is_directory: bool;
    max_name_length: u64 = 0;

    while !cancel_search && get_next_directory_entry(&iterator, &name, &is_directory) {
        if is_directory {
            if ignore_directory(name, workspace) continue;
            sub_directory := get_or_create_directory(name, parent_directory, sub_directories);
            if sub_directory.name.length > max_name_length {
                max_name_length = sub_directory.name.length;
            }
            array_insert(&pending_directories, sub_directory, allocate, reallocate);
        }
        else if !ignore_file(name, workspace) {
            atomic_increment(&searches_in_progress);
            search_file(name, parent_directory);
        }
    }

    finish_directory_search(&iterator);
    trigger_window_update();

    if pending_directories.length {
        sub_path_buffer: Array<u8>[path.length + 1 + max_name_length + 1];
        memory_copy(sub_path_buffer.data, path.data, path.length);
        sub_path_buffer[path.length] = '/';

        each sub_directory in pending_directories {
            if cancel_search break;

            sub_path_length := path.length + 1 + sub_directory.name.length;
            memory_copy(sub_path_buffer.data + path.length + 1, sub_directory.name.data, sub_directory.name.length);
            sub_path_buffer[sub_path_length] = 0;

            sub_path: string = { length = sub_path_length; data = sub_path_buffer.data; }
            search_directory(workspace, sub_path, sub_directory, &sub_directory.sub_directories);
        }
    }
}

file_types_to_ignore: Array<string> = [".a", ".dll", ".exe", ".pdb", ".so"]

bool ignore_file(string file, Workspace* workspace) {
    dot_index := file.length - 1;
    while dot_index >= 0 && file[dot_index] != '.' {
        dot_index--;
    }

    if dot_index >= 0 {
        extension: string = {
            length = file.length - dot_index;
            data = file.data + dot_index;
        }

        if binary_search(file_types_to_ignore, extension, string_compare) >= 0 {
            return true;
        }

        if !workspace.has_complex_excluded_extensions && workspace.excluded_extensions.length > 0 {
            if binary_search(workspace.excluded_extensions, extension, string_compare) >= 0 {
                return true;
            }
        }
    }

    if workspace.has_complex_excluded_extensions {
        each file_type in workspace.excluded_extensions {
            if ends_with(file, file_type) {
                return true;
            }
        }
    }

    return false;
}

bool is_file_binary(File file) {
    binary_file_buffer_size := 500; #const
    binary_file_buffer: CArray<u8>[binary_file_buffer_size];

    success, read := read_file_into_buffer(file, &binary_file_buffer, binary_file_buffer_size);
    if !success return true;

    return simd_contains_zero_byte(&binary_file_buffer[0], cast(u64, read));
}

search_file(string file_name, Directory* parent_directory) {
    allocate_string_for_search_result(&file_name);

    data: JobData;
    data.multiple.value1 = file_name;
    data.multiple.value2 = parent_directory;

    queue_work(search_file_job, data);
}

struct LocalSearchMatch {
    line_number: int;
    column: int;
    line: string;
}

search_file_job(int thread, JobData data) {
    defer atomic_decrement(&searches_in_progress);

    if cancel_search || search_results.length >= max_search_results return;

    file_name := data.multiple.value1;
    parent_directory: Directory* = data.multiple.value2;

    path := get_full_path(file_name, parent_directory);
    success, file_handle := open_file(path);
    if !success return;

    if is_file_binary(file_handle) {
        close_file(file_handle);
        return;
    }

    found, file := read_file(file_handle, allocate);
    if !found return;

    defer free_allocation(file.data);

    stack_matches: Array<LocalSearchMatch>[64];
    local_matches := stack_matches;
    local_matches_capacity := stack_matches.length;
    local_matches_heap := false;
    local_match_count := 0;

    defer if local_matches_heap free_allocation(local_matches.data);

    first_char := search_filter[0];
    filter_length := cast(u64, search_filter.length);
    file_length := cast(u64, file.length);
    max_line_chars := cast(u64, global_font_config.max_chars_per_line);
    filter_has_newline := simd_find_byte(search_filter.data, filter_length, '\n') >= 0;

    line_number := 1;
    counted_until: u64 = 0;
    index: u64 = 0;

    while index < file_length {
        if cancel_search || search_results.length >= max_search_results break;

        match_index: u64;
        if !filter_has_newline {
            found_offset := simd_find_substring(file.data + index, file_length - index, search_filter.data, filter_length);
            if found_offset < 0 break;
            match_index = index + cast(u64, found_offset);
        }
        else {
            found_offset := simd_find_byte(file.data + index, file_length - index, first_char);
            if found_offset < 0 break;
            match_index = index + cast(u64, found_offset);

            if file_length - match_index < filter_length break;

            match := true;
            filter_index: u64 = 1;
            file_index := match_index + 1;
            while filter_index < filter_length && file_index < file_length {
                test_char := file[file_index];
                filter_char := search_filter[filter_index];
                if test_char == '\r' {
                    file_index++;
                }
                else if test_char != filter_char {
                    match = false;
                    break;
                }
                else {
                    filter_index++;
                    file_index++;
                }
            }

            if !match || filter_index != filter_length {
                index = match_index + 1;
                continue;
            }
        }

        line_number += cast(int, simd_count_byte(file.data + counted_until, match_index - counted_until, '\n'));
        counted_until = match_index;

        previous_newline := simd_find_byte_reverse(file.data, match_index, '\n');
        line_start: u64 = 0;
        if previous_newline >= 0 {
            line_start = cast(u64, previous_newline) + 1;
        }
        column := cast(int, match_index - line_start + 1);

        max_length := file_length - line_start;
        if max_length > max_line_chars {
            max_length = max_line_chars;
        }

        snippet_newline := simd_find_byte(file.data + line_start, max_length, '\n');
        line_length := max_length;
        if snippet_newline >= 0 {
            line_length = cast(u64, snippet_newline);
        }
        line: string = { length = cast(s64, line_length); data = file.data + line_start; }

        if local_match_count == local_matches_capacity {
            new_capacity := local_matches_capacity * 2;
            new_data: LocalSearchMatch* = allocate(new_capacity * size_of(LocalSearchMatch));
            memory_copy(new_data, local_matches.data, local_match_count * size_of(LocalSearchMatch));
            if local_matches_heap free_allocation(local_matches.data);
            local_matches.data = new_data;
            local_matches.length = new_capacity;
            local_matches_capacity = new_capacity;
            local_matches_heap = true;
        }

        local_matches[local_match_count++] = {
            line_number = line_number;
            column = column;
            line = line;
        }

        if local_match_count >= max_search_results break;

        // Skip to the end of the current line
        next_newline := simd_find_byte(file.data + match_index, file_length - match_index, '\n');
        if next_newline < 0 break;

        index = match_index + cast(u64, next_newline) + 1;
        line_number++;
        counted_until = index;
    }

    if local_match_count > 0 && !cancel_search {
        semaphore_wait(&search_result_mutex);

        if search_results.length < max_search_results {
            cache_file: SearchResultCacheFile = {
                file = file_name;
                directory = parent_directory;
            }
            array_insert(&pending_search_results_cache, cache_file, allocate, reallocate);

            each m in local_match_count {
                match_entry := local_matches[m];
                if !add_search_result(file_name, parent_directory, match_entry.line_number, match_entry.column, match_entry.line) break;
            }
        }

        semaphore_release(&search_result_mutex);
        trigger_window_update();
    }
}

add_file_entry(string name, Directory* parent_directory) {
    if file_entries.length == file_entries_allocated {
        old_data := file_entries.data;
        old_size := file_entries_allocated * size_of(ListEntry);

        if file_entries_allocated == 0 {
            file_entries_allocated = file_entries_initial_size;
        }
        else {
            file_entries_allocated *= 2;
        }
        new_data := allocate(file_entries_allocated * size_of(ListEntry));
        if old_size {
            memory_copy(new_data, file_entries.data, old_size);
        }

        file_entries.data = new_data;
        free_allocation(old_data);
    }

    allocate_string_for_search_result(&name);

    file_entries[file_entries.length] = {
        key = file_entries.length;
        name = name;
        directory = parent_directory;
    }

    file_entries.length++;
}

bool add_search_result(string file, Directory* parent_directory, int line, int column, string line_text) {
    if search_results.length >= max_search_results return false;

    if search_results.length == search_results_allocated {
        old_data := search_results.data;
        old_size := search_results_allocated * size_of(ListEntry);

        if search_results_allocated == 0 {
            search_results_allocated = search_results_initial_size;
        }
        else {
            search_results_allocated *= 2;
        }
        new_data := allocate(search_results_allocated * size_of(ListEntry));
        if old_size {
            memory_copy(new_data, search_results.data, old_size);
        }

        search_results.data = new_data;
        free_allocation(old_data);
    }

    allocate_string_for_search_result(&line_text);

    search_results[search_results.length] = {
        key = search_results.length;
        name = file;
        directory = parent_directory;
        value1 = line;
        value2 = column;
        value3 = line_text;
    }

    search_results.length++;

    return true;
}

struct SearchResultsStrings {
    cursor: u64;
    pointer: u8*;
    next: SearchResultsStrings*;
}
search_results_strings_size := 50000; #const
search_results_strings_head: SearchResultsStrings*;

reset_search_results_strings() {
    chunk := search_results_strings_head;
    while chunk {
        chunk.cursor = 0;
        chunk = chunk.next;
    }
}

void allocate_string_for_search_result(string* value) {
    old_data := value.data;
    value.data = allocate_for_search_result(value.length);
    memory_copy(value.data, old_data, value.length);
}

SearchResultsStrings* create_search_results_strings_chunk(u64 initial_cursor) {
    chunk := new<SearchResultsStrings>();
    chunk.cursor = initial_cursor;
    chunk.pointer = allocate(search_results_strings_size);
    chunk.next = null;
    return chunk;
}

void* allocate_for_search_result(u64 length) {
    assert(length < search_results_strings_size);

    if search_results_strings_head == null {
        new_chunk := create_search_results_strings_chunk(length);
        if compare_exchange(&search_results_strings_head, new_chunk, null) == null {
            return new_chunk.pointer;
        }
        free_allocation(new_chunk.pointer);
        free_allocation(new_chunk);
    }

    chunk := search_results_strings_head;
    while true {
        while true {
            cursor := chunk.cursor;
            if cursor + length >= search_results_strings_size break;

            if compare_exchange(&chunk.cursor, cursor + length, cursor) == cursor {
                return chunk.pointer + cursor;
            }
        }

        if chunk.next == null {
            new_chunk := create_search_results_strings_chunk(length);
            if compare_exchange(&chunk.next, new_chunk, null) == null {
                return new_chunk.pointer;
            }
            free_allocation(new_chunk.pointer);
            free_allocation(new_chunk);
        }

        chunk = chunk.next;
    }

    return null;
}
