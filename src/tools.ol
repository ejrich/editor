struct ToolSchema {
    type: ToolSchemaType;
    name: string;
    description: string;
    parameters: JsonSchema;
}

enum ToolSchemaType {
    function = 1;
}

interface string, bool ToolCall(Workspace* workspace, string arguments)

struct Tool {
    name: string;
    call: ToolCall;
    read_only: bool;
}

tools: Array<Tool>;
tool_schemas: Array<ToolSchema>;
read_only_tool_schemas: Array<ToolSchema>;

struct SetTitleArguments {
    ["The title of the session"]
    title: string;
}

struct SetTitleOutput {
    ["If the title was able to be set"]
    success: bool;
    ["Error message if unable to set the title"]
    error: string;
}

[tool, "Sets the title of the agent session", read_only]
string, bool set_title(Workspace* workspace, SetTitleArguments args, SetTitleOutput output) {
    old_title := workspace.agent_data.title;
    workspace.agent_data.title = copy_string(args.title);

    if !string_is_empty(old_title) {
        free_allocation(old_title.data);
    }

    return "{\"success\":true}", false;
}

struct ReadFileArguments {
    ["The path of the file to read"]
    file: string;
}

struct ReadFileOutput {
    ["If the file was able to be read"]
    success: bool;
    ["The path of the file that was read"]
    file: string;
    ["The contents of the file"]
    text: string;
    ["Error message if unable to read the file"]
    error: string;
}

[tool, "Reads the entire text of a requested file", read_only]
string, bool read_file_text(Workspace* workspace, ReadFileArguments args, ReadFileOutput output) {
    if !is_valid_workspace_relative_path(args.file) return "{\"success\":false,\"error\":\"Invalid file path\"}", false;

    path := temp_string(workspace.directory, "/", args.file);
    if !file_exists(path) return "{\"success\":false,\"error\":\"File doesn't exist\"}", false;
    if is_directory(path) return "{\"success\":false,\"error\":\"Path is a directory\"}", false;

    semaphore_wait(&workspace.buffers_mutex);
    buffer := open_workspace_file_buffer(workspace, path, args.file);
    if buffer == null {
        semaphore_release(&workspace.buffers_mutex);
        return "{\"success\":false,\"error\":\"Unable to load file\"}", false;
    }

    if buffer.is_binary {
        semaphore_release(&workspace.buffers_mutex);
        return "{\"success\":false,\"error\":\"Cannot read binary file\"}", false;
    }

    text := read_buffer_lines(buffer, 1, buffer.line_count);
    semaphore_release(&workspace.buffers_mutex);

    update_message := temp_string("Read '", args.file, "'\n");
    add_to_agent_buffer(workspace, update_message);

    output = {
        success = true;
        file = args.file;
        text = text;
    }

    output_json := serialize_json(output);
    free_allocation(output.text.data);
    return output_json, true;
}

struct ReadFileLineArguments {
    ["The path of the file to read"]
    file: string;
    ["The first line to include in the response"]
    start: u32;
    ["The last line to include in the response"]
    end: u32;
}

struct ReadFileLinesOutput {
    ["If the file was able to be read"]
    success: bool;
    ["The path of the file that was read"]
    file: string;
    ["The first line read, may be different than the request"]
    start_line: u32;
    ["The last line read, may be different than the request"]
    end_line: u32;
    ["The text of the queried lines in the file"]
    text: string;
    ["Error message if unable to read the file"]
    error: string;
}

[tool, "Reads a block of lines from a requested file", read_only]
string, bool read_file_lines(Workspace* workspace, ReadFileLineArguments args, ReadFileLinesOutput output) {
    if !is_valid_workspace_relative_path(args.file) return "{\"success\":false,\"error\":\"Invalid file path\"}", false;

    path := temp_string(workspace.directory, "/", args.file);
    if !file_exists(path) return "{\"success\":false,\"error\":\"File doesn't exist\"}", false;
    if is_directory(path) return "{\"success\":false,\"error\":\"Path is a directory\"}", false;

    semaphore_wait(&workspace.buffers_mutex);
    buffer := open_workspace_file_buffer(workspace, path, args.file);
    if buffer == null {
        semaphore_release(&workspace.buffers_mutex);
        return "{\"success\":false,\"error\":\"Unable to load file\"}", false;
    }

    if buffer.is_binary {
        semaphore_release(&workspace.buffers_mutex);
        return "{\"success\":false,\"error\":\"Cannot read binary file\"}", false;
    }

    start_line := clamp(args.start, 1, buffer.line_count);
    end_line := clamp(args.end, 1, buffer.line_count);
    if end_line < start_line end_line = start_line;

    text := read_buffer_lines(buffer, start_line, end_line);
    semaphore_release(&workspace.buffers_mutex);

    update_message := format_string("Read '%' lines %-%\n", allocate, args.file, start_line, end_line);
    add_to_agent_buffer(workspace, update_message);
    free_allocation(update_message.data);

    output = {
        success = true;
        file = args.file;
        start_line = start_line;
        end_line = end_line;
        text = text;
    }

    output_json := serialize_json(output);
    free_allocation(output.text.data);
    return output_json, true;
}

struct CreateFileArguments {
    ["The path and name of the new file"]
    file_path: string;
    ["The initial text to create the file with"]
    text: string;
}

struct CreateFileOutput {
    file_path: string;
    ["If creating the file was successful"]
    success: bool;
    ["Error message if creating the file was unsuccessful"]
    error: string;
}

[tool, "Creates a file with the specified text"]
string, bool create_file(Workspace* workspace, CreateFileArguments args, CreateFileOutput output) {
    if !is_valid_workspace_relative_path(args.file_path) return "{\"success\":false,\"error\":\"Invalid file path\"}", false;

    path := temp_string(workspace.directory, "/", args.file_path);
    if file_exists(path) return "{\"success\":false,\"error\":\"File already exists\"}", false;

    semaphore_wait(&workspace.buffers_mutex);
    buffer := open_workspace_file_buffer(workspace, path, args.file_path);
    if buffer == null {
        semaphore_release(&workspace.buffers_mutex);
        return "{\"success\":false,\"error\":\"Unable to create file\"}", false;
    }

    reset_buffer_contents(buffer);
    add_text_to_end_of_buffer(buffer, args.text, false);
    calculate_line_digits(buffer);
    clamp_workspace_buffer_windows(workspace, buffer);
    success, lines, bytes, saved_file := save_buffer(workspace, buffer);
    semaphore_release(&workspace.buffers_mutex);

    if !success return "{\"success\":false,\"error\":\"Unable to save file\"}", false;

    update_message := format_string("Created '%' with % bytes\n", allocate, args.file_path, args.text.length);
    add_to_agent_buffer(workspace, update_message);
    free_allocation(update_message.data);

    output = {
        file_path = args.file_path;
        success = true;
    }
    output_json := serialize_json(output);
    return output_json, true;
}

struct WriteFileArguments {
    ["The path of the file to write"]
    file: string;
    ["Commands for how to edit the file, applied sequentially in order (line numbers reflect prior commands)"]
    write_commands: Array<WriteFileCommand>;
}

struct WriteFileCommand {
    ["What the command to run on the file: 'Insert' will add text at start_line, 'Delete' will delete from the start_line to end_line, and 'Overwrite' will delete from start_line to end_line and write the text at start_line"]
    type: WriteFileCommandType;
    ["The starting line of the command"]
    start_line: u32;
    ["The end line of the command"]
    end_line: u32;
    ["The text to insert for the 'Insert' and 'Overwrite' commands"]
    text: string;
}

enum WriteFileCommandType {
    Insert = 1;
    Delete;
    Overwrite;
}

struct WriteFileOutput {
    ["If the file was written to using the given commands"]
    success: bool;
    ["The number of lines that were written by the commands"]
    lines_written: u32;
    ["The number of lines that were deleted by the commands"]
    lines_deleted: u32;
    ["Error message if the file was not written to"]
    error: string;
}

[tool, "Writes to a file with commands"]
string, bool write_file(Workspace* workspace, WriteFileArguments args, WriteFileOutput output) {
    defer free_allocation(args.write_commands.data);

    if !is_valid_workspace_relative_path(args.file) return "{\"success\":false,\"error\":\"Invalid file path\"}", false;

    path := temp_string(workspace.directory, "/", args.file);
    if !file_exists(path) return "{\"success\":false,\"error\":\"File doesn't exist\"}", false;
    if is_directory(path) return "{\"success\":false,\"error\":\"Path is a directory\"}", false;

    each command in args.write_commands {
        switch command.type {
            case WriteFileCommandType.Insert;
            case WriteFileCommandType.Delete;
            case WriteFileCommandType.Overwrite; {}
            default; return "{\"success\":false,\"error\":\"Invalid write command type\"}", false;
        }
    }

    semaphore_wait(&workspace.buffers_mutex);
    buffer := open_workspace_file_buffer(workspace, path, args.file);
    if buffer == null {
        semaphore_release(&workspace.buffers_mutex);
        return "{\"success\":false,\"error\":\"Unable to open file\"}", false;
    }

    if buffer.is_binary {
        semaphore_release(&workspace.buffers_mutex);
        return "{\"success\":false,\"error\":\"Cannot write to binary file\"}", false;
    }

    each command in args.write_commands {
        start_line: u32;
        if command.start_line > 0 {
            start_line = clamp(command.start_line - 1, 0, buffer.line_count - 1);
        }

        end_line: u32;
        if command.end_line > 0 {
            end_line = clamp(command.end_line - 1, 0, buffer.line_count - 1);
        }
        if end_line < start_line {
            end_line = start_line;
        }

        line_range := end_line - start_line;

        switch command.type {
            case WriteFileCommandType.Insert; {
                if command.start_line > buffer.line_count {
                    insert_line := buffer.line_count;
                    change := begin_buffer_change(buffer, -1, 0, 0, buffer.line_count - 1);

                    line := get_buffer_line(buffer, buffer.line_count - 1);
                    line = add_new_line(null, buffer, line, false, false);
                    lines_written := add_text_lines_to_buffer(buffer, line, command.text);

                    record_buffer_change(buffer, change, insert_line, insert_line + lines_written, 0, insert_line + lines_written);
                    output.lines_written += lines_written + 1;
                }
                else {
                    change := begin_buffer_change(buffer, -1, 0, 0, start_line);

                    line := get_buffer_line(buffer, start_line);
                    line = add_new_line(null, buffer, line, true, false);
                    lines_written := add_text_lines_to_buffer(buffer, line, command.text);

                    record_buffer_change(buffer, change, start_line, start_line + lines_written, 0, start_line + lines_written);
                    output.lines_written += lines_written + 1;
                }
            }
            case WriteFileCommandType.Delete; {
                change := begin_buffer_change(buffer, start_line, end_line, 0, start_line);

                line := get_buffer_line(buffer, start_line);
                if start_line == 0 && end_line >= buffer.line_count - 1 {
                    delete_from_line(line, 0, line.length - 1);
                    delete_lines_in_range(buffer, line, line_range, false);
                    record_buffer_change(buffer, change, 0, 0, 0, 0);
                }
                else {
                    delete_lines_in_range(buffer, line, line_range, true);
                    record_buffer_change(buffer, change, -1, 0, 0, clamp(start_line, 0, buffer.line_count - 1));
                }
                output.lines_deleted += line_range + 1;
            }
            case WriteFileCommandType.Overwrite; {
                change := begin_buffer_change(buffer, start_line, end_line, 0, start_line);

                line := get_buffer_line(buffer, start_line);
                delete_from_line(line, 0, line.length - 1);
                delete_lines_in_range(buffer, line, line_range, false);
                lines_written := add_text_lines_to_buffer(buffer, line, command.text);

                record_buffer_change(buffer, change, start_line, start_line + lines_written, 0, start_line + lines_written);
                output.lines_deleted += line_range + 1;
                output.lines_written += lines_written + 1;
            }
        }
    }

    calculate_line_digits(buffer);
    saved, lines, bytes, saved_file := save_buffer(workspace, buffer);
    if !saved {
        reloaded_index := get_or_open_file_buffer(workspace, path, args.file, false, reload = true, force_allocation = true);
        if reloaded_index >= 0 {
            buffer = &workspace.buffers[reloaded_index];
        }
    }
    clamp_workspace_buffer_windows(workspace, buffer);
    semaphore_release(&workspace.buffers_mutex);

    if !saved {
        return "{\"success\":false,\"error\":\"Unable to save file\"}", false;
    }

    update_message := format_string("Wrote to '%' +% -%\n", allocate, args.file, output.lines_written, output.lines_deleted);
    add_to_agent_buffer(workspace, update_message);
    free_allocation(update_message.data);

    output.success = true;
    output_json := serialize_json(output);
    return output_json, true;
}

struct RenameFileArguments {
    ["The path of the file to rename"]
    file: string;
    ["The new path to rename the file"]
    new_path: string;
}

struct RenameFileOutput {
    ["If renaming the file was successful"]
    success: bool;
    ["The new path of the file"]
    new_path: string;
    ["Error message if the file was not renamed"]
    error: string;
}

[tool, "Renames a file"]
string, bool rename_file(Workspace* workspace, RenameFileArguments args, RenameFileOutput output) {
    if !is_valid_workspace_relative_path(args.file) || !is_valid_workspace_relative_path(args.new_path) {
        return "{\"success\":false,\"error\":\"Invalid file path\"}", false;
    }

    path := temp_string(workspace.directory, "/", args.file);
    if !file_exists(path) return "{\"success\":false,\"error\":\"File doesn't exist\"}", false;
    if is_directory(path) return "{\"success\":false,\"error\":\"Path is a directory\"}", false;

    new_path := temp_string(workspace.directory, "/", args.new_path);
    if file_exists(new_path) return "{\"success\":false,\"error\":\"New file already exists\"}", false;

    buffer_exists := false;
    semaphore_wait(&workspace.buffers_mutex);
    each buffer in workspace.buffers {
        if buffer.relative_path == args.file {
            new_relative_path := args.new_path;
            allocate_strings(&new_relative_path);
            old_path := buffer.relative_path;
            old_path_allocated := buffer.path_allocated;

            if buffer.is_binary {
                create_directories_recursively(new_path);
                if !rename_file(path, new_path) {
                    free_allocation(new_relative_path.data);
                    semaphore_release(&workspace.buffers_mutex);
                    return "{\"success\":false,\"error\":\"Unable to rename file\"}", false;
                }
                buffer.relative_path = new_relative_path;
                buffer.path_allocated = true;
                buffer.syntax = get_syntax_for_file(new_path);
                if old_path_allocated {
                    free_allocation(old_path.data);
                }
                buffer_exists = true;
                break;
            }

            buffer.relative_path = new_relative_path;
            buffer.path_allocated = true;

            success, lines, bytes, file := save_buffer(workspace, &buffer);
            if !success {
                buffer.relative_path = old_path;
                buffer.path_allocated = old_path_allocated;
                free_allocation(new_relative_path.data);
                semaphore_release(&workspace.buffers_mutex);
                return "{\"success\":false,\"error\":\"Unable to save new file\"}", false;
            }
            if !delete_file(path) {
                delete_file(new_path);
                buffer.relative_path = old_path;
                buffer.path_allocated = old_path_allocated;
                free_allocation(new_relative_path.data);
                semaphore_release(&workspace.buffers_mutex);
                return "{\"success\":false,\"error\":\"Unable to delete old file\"}", false;
            }
            if old_path_allocated {
                free_allocation(old_path.data);
            }
            buffer.syntax = get_syntax_for_file(new_path);
            invalidate_syntax_cache(&buffer, 0);

            buffer_exists = true;
            break;
        }
    }
    semaphore_release(&workspace.buffers_mutex);

    if !buffer_exists {
        create_directories_recursively(new_path);
        if !rename_file(path, new_path) {
            return "{\"success\":false,\"error\":\"Unable to rename file\"}", false;
        }
    }

    update_message := temp_string("Renamed '", args.file, "' to '", args.new_path, "'\n");
    add_to_agent_buffer(workspace, update_message);

    output = {
        success = true;
        new_path = args.new_path;
    }

    output_json := serialize_json(output);
    return output_json, true;
}

struct DeleteFileArguments {
    ["The path of the file to delete"]
    file: string;
}

struct DeleteFileOutput {
    ["If the file was deleted"]
    success: bool;
    ["Error message if the file was not deleted"]
    error: string;
}

[tool, "Deletes a file"]
string, bool delete_file(Workspace* workspace, DeleteFileArguments args, DeleteFileOutput output) {
    if !is_valid_workspace_relative_path(args.file) return "{\"success\":false,\"error\":\"Invalid file path\"}", false;

    path := temp_string(workspace.directory, "/", args.file);
    if !file_exists(path) return "{\"success\":false,\"error\":\"File doesn't exist\"}", false;
    if is_directory(path) return "{\"success\":false,\"error\":\"Path is a directory\"}", false;
    if !delete_file(path) return "{\"success\":false,\"error\":\"Unable to delete file\"}", false;

    clear_deleted_workspace_buffer(workspace, args.file);

    update_message := temp_string("Deleted '", args.file, "'\n");
    add_to_agent_buffer(workspace, update_message);

    return "{\"success\":true}", false;
}

struct FindFilesArguments {
    ["Query for files, not a regex"]
    query: string;
}

struct FindFilesOutput {
    ["Files that match the query"]
    results: Array<string>;
}

[tool, "Searches for files", read_only]
string, bool find_files(Workspace* workspace, FindFilesArguments args, FindFilesOutput output) {
    update_message := temp_string("Searching for files '", args.query, "'");
    add_to_agent_buffer(workspace, update_message);

    output.results = find_files(workspace, args.query, 20);

    update_message = format_string(" - Found % files\n", allocate, output.results.length);
    add_to_agent_buffer(workspace, update_message);
    free_allocation(update_message.data);

    output_json := serialize_json(output);

    if output.results.length {
        each result in output.results {
            free_allocation(result.data);
        }
        free_allocation(output.results.data);
    }

    return output_json, true;
}

struct SearchArguments {
    ["Text to search for, not a regex but can include '\\\\n'"]
    query: string;
    ["Optional file filter for searches, use empty string for no filter"]
    filter: string;
}

struct SearchOutput {
    ["Results that match the text"]
    results: Array<SearchResult>;
}

struct SearchResult {
    ["The file where the text was found"]
    file: string;
    ["The line where the text was found"]
    line: u32;
    ["The column where the text was found"]
    column: u32;
}

[tool, "Searches for text", read_only]
string, bool search_for_text(Workspace* workspace, SearchArguments args, SearchOutput output) {
    update_message := temp_string("Searching for text '", args.query, "'");
    add_to_agent_buffer(workspace, update_message);

    output.results = search_for_text(workspace, args.filter, args.query, 20);

    update_message = format_string(" - Found % results\n", allocate, output.results.length);
    add_to_agent_buffer(workspace, update_message);
    free_allocation(update_message.data);

    output_json := serialize_json(output);

    if output.results.length {
        each result in output.results {
            free_allocation(result.file.data);
        }
        free_allocation(output.results.data);
    }

    return output_json, true;
}

struct StatusCheckArguments {
    ["Message to update the client"]
    message: string;
}

struct StatusCheckOutput {
    completed: bool;
}

[tool, "Give the user a status update", read_only]
string, bool status_check(Workspace* workspace, StatusCheckArguments args, StatusCheckOutput output) {
    add_to_agent_buffer(workspace, args.message);
    add_agent_buffer_new_lines(workspace, 2);
    return "{\"completed\":true}", false;
}

#private

bool is_valid_workspace_relative_path(string relative_path) {
    if string_is_empty(relative_path) return false;
    if relative_path[0] == '/' || relative_path[0] == '\\' return false;
    if relative_path.length >= 2 && relative_path[1] == ':' return false;

    segment_start: u64 = 0;
    each i in relative_path.length {
        char := relative_path[i];
        if char == 0 return false;
        if char == '/' || char == '\\' {
            segment_length := i - segment_start;
            if segment_length == 2 && relative_path[segment_start] == '.' && relative_path[segment_start + 1] == '.' {
                return false;
            }
            segment_start = i + 1;
        }
    }

    segment_length := relative_path.length - segment_start;
    if segment_length == 2 && relative_path[segment_start] == '.' && relative_path[segment_start + 1] == '.' {
        return false;
    }

    return true;
}

reset_buffer_contents(Buffer* buffer) {
    clear_buffer_changes(buffer);
    free_lines(buffer.lines);
    line := allocate_line();
    buffer.lines = line;
    buffer.last_line = line;
    buffer.line_count = 1;
    buffer.line_count_digits = 1;
    buffer.is_binary = false;
    buffer.hex_view = false;
    buffer.has_changes = false;
    invalidate_syntax_cache(buffer, 0);
}

clamp_buffer_window_chain(BufferWindow* window, int buffer_index, Buffer* buffer) {
    while window {
        if window.buffer_index == buffer_index {
            window.line = clamp(window.line, 0, buffer.line_count - 1);
            window.start_line = clamp(window.start_line, 0, buffer.line_count - 1);
            line := get_buffer_line(buffer, window.line);
            if line != null && window.cursor > line.length {
                window.cursor = line.length;
            }
        }
        window = window.next;
    }
}

clamp_workspace_buffer_windows(Workspace* workspace, Buffer* buffer) {
    buffer_index := -1;
    each workspace_buffer, i in workspace.buffers {
        if &workspace_buffer == buffer {
            buffer_index = i;
            break;
        }
    }
    if buffer_index < 0 return;

    clamp_buffer_window_chain(workspace.left_window.buffer_window, buffer_index, buffer);
    clamp_buffer_window_chain(workspace.right_window.buffer_window, buffer_index, buffer);
}

clear_deleted_workspace_buffer(Workspace* workspace, string relative_path) {
    semaphore_wait(&workspace.buffers_mutex);
    each buffer, i in workspace.buffers {
        if buffer.relative_path == relative_path {
            reset_buffer_contents(&buffer);
            clamp_buffer_window_chain(workspace.left_window.buffer_window, i, &buffer);
            clamp_buffer_window_chain(workspace.right_window.buffer_window, i, &buffer);
            break;
        }
    }
    semaphore_release(&workspace.buffers_mutex);
}

string read_buffer_lines(Buffer* buffer, int start, int end) {
    start = clamp(start, 1, buffer.line_count);
    end = clamp(end, 1, buffer.line_count);
    if end < start end = start;

    start_line := buffer.lines;
    line_number := 1;

    while line_number < start {
        start_line = start_line.next;
        line_number++;
    }

    text: string;
    line := start_line;
    while line_number <= end {
        text.length += line.length + 1;
        line = line.next;
        line_number++;
    }

    line_number = start;
    line = start_line;
    text.data = allocate(text.length);

    i: u64;
    while line_number <= end {
        copy_length := clamp(line.length, 0, line_buffer_length);
        memory_copy(text.data + i, line.data.data, copy_length);
        i += copy_length;

        child := line.child;
        while child {
            memory_copy(text.data + i, child.data.data, child.length);
            i += child.length;
            child = child.next;
        }

        text[i++] = '\n';

        line = line.next;
        line_number++;
    }

    assert(i == text.length);

    return text;
}
