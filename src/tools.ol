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

    buffer: Buffer*;
    while true {
        buffer = open_workspace_file_buffer(workspace, path, args.file);
        if buffer == null {
            return "{\"success\":false,\"error\":\"Unable to load file\"}", false;
        }

        lock_buffer_read(buffer);
        if !buffer.closed break;
        unlock_buffer_read(buffer);
    }
    if buffer.is_binary {
        unlock_buffer_read(buffer);
        return "{\"success\":false,\"error\":\"Cannot read binary file\"}", false;
    }

    text := read_buffer_lines(buffer, 1, buffer.line_count);
    unlock_buffer_read(buffer);

    update_message := temp_string("Read '", args.file, "'");
    add_agent_tool_log(workspace, update_message);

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

    buffer: Buffer*;
    while true {
        buffer = open_workspace_file_buffer(workspace, path, args.file);
        if buffer == null {
            return "{\"success\":false,\"error\":\"Unable to load file\"}", false;
        }

        lock_buffer_read(buffer);
        if !buffer.closed break;
        unlock_buffer_read(buffer);
    }
    if buffer.is_binary {
        unlock_buffer_read(buffer);
        return "{\"success\":false,\"error\":\"Cannot read binary file\"}", false;
    }

    start_line := clamp(args.start, 1, buffer.line_count);
    end_line := clamp(args.end, 1, buffer.line_count);
    if end_line < start_line end_line = start_line;

    text := read_buffer_lines(buffer, start_line, end_line);
    unlock_buffer_read(buffer);

    update_message := format_string("Read '%' lines %-%", allocate, args.file, start_line, end_line);
    add_agent_tool_log(workspace, update_message);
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

    buffer: Buffer*;
    while true {
        buffer = open_workspace_file_buffer(workspace, path, args.file_path);
        if buffer == null {
            return "{\"success\":false,\"error\":\"Unable to create file\"}", false;
        }

        lock_buffer_write(buffer);
        if !buffer.closed break;
        unlock_buffer_write(buffer);
    }
    reset_buffer_contents(buffer);
    add_text_to_end_of_buffer(buffer, args.text, false);
    calculate_line_digits(buffer);
    clamp_workspace_buffer_windows(workspace, buffer);
    success, lines, bytes, saved_file := save_buffer_unlocked(workspace, buffer);
    unlock_buffer_write(buffer);

    if !success return "{\"success\":false,\"error\":\"Unable to save file\"}", false;

    update_message := format_string("Created '%' with % bytes", allocate, args.file_path, args.text.length);
    add_agent_tool_log(workspace, update_message);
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

    buffer: Buffer*;
    while true {
        buffer = open_workspace_file_buffer(workspace, path, args.file);
        if buffer == null {
            return "{\"success\":false,\"error\":\"Unable to open file\"}", false;
        }

        lock_buffer_write(buffer);
        if !buffer.closed break;
        unlock_buffer_write(buffer);
    }
    if buffer.is_binary {
        unlock_buffer_write(buffer);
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
    saved, lines, bytes, saved_file := save_buffer_unlocked(workspace, buffer);
    if saved {
        clamp_workspace_buffer_windows(workspace, buffer);
        unlock_buffer_write(buffer);
    }
    else {
        unlock_buffer_write(buffer);
        reloaded := get_or_open_file_buffer(workspace, path, args.file, false, reload = true, force_allocation = true);
        if reloaded != null {
            buffer = reloaded;
        }
        lock_buffer_read(buffer);
        clamp_workspace_buffer_windows(workspace, buffer);
        unlock_buffer_read(buffer);
    }

    if !saved {
        return "{\"success\":false,\"error\":\"Unable to save file\"}", false;
    }

    update_message := format_string("Wrote to '%' +% -%", allocate, args.file, output.lines_written, output.lines_deleted);
    add_agent_tool_log(workspace, update_message);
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
    buffer := find_workspace_buffer(workspace, args.file);
    if buffer != null {
        lock_buffer_write(buffer);
        if buffer.closed {
            unlock_buffer_write(buffer);
            buffer = null;
        }
    }
    if buffer != null {
        new_relative_path := args.new_path;
        allocate_strings(&new_relative_path);
        new_path_hash := hash_buffer_path(new_relative_path);
        old_path := buffer.relative_path;
        old_path_hash := buffer.path_hash;
        old_path_allocated := buffer.path_allocated;

        if buffer.is_binary {
            create_directories_recursively(new_path);
            if !rename_file(path, new_path) {
                free_allocation(new_relative_path.data);
                unlock_buffer_write(buffer);
                return "{\"success\":false,\"error\":\"Unable to rename file\"}", false;
            }
            buffer.relative_path = new_relative_path;
            buffer.path_hash = new_path_hash;
            buffer.path_allocated = true;
            buffer.syntax = get_syntax_for_file(new_path);
            if old_path_allocated {
                free_allocation(old_path.data);
            }
            unlock_buffer_write(buffer);
            buffer_exists = true;
        }
        else {
            buffer.relative_path = new_relative_path;
            buffer.path_hash = new_path_hash;
            buffer.path_allocated = true;

            success, lines, bytes, file := save_buffer_unlocked(workspace, buffer);
            if !success {
                buffer.relative_path = old_path;
                buffer.path_hash = old_path_hash;
                buffer.path_allocated = old_path_allocated;
                free_allocation(new_relative_path.data);
                unlock_buffer_write(buffer);
                return "{\"success\":false,\"error\":\"Unable to save new file\"}", false;
            }
            if !delete_file(path) {
                delete_file(new_path);
                buffer.relative_path = old_path;
                buffer.path_hash = old_path_hash;
                buffer.path_allocated = old_path_allocated;
                free_allocation(new_relative_path.data);
                unlock_buffer_write(buffer);
                return "{\"success\":false,\"error\":\"Unable to delete old file\"}", false;
            }
            if old_path_allocated {
                free_allocation(old_path.data);
            }
            buffer.syntax = get_syntax_for_file(new_path);
            invalidate_syntax_cache(buffer, 0);
            unlock_buffer_write(buffer);

            buffer_exists = true;
        }
    }

    if !buffer_exists {
        create_directories_recursively(new_path);
        if !rename_file(path, new_path) {
            return "{\"success\":false,\"error\":\"Unable to rename file\"}", false;
        }
    }

    update_message := temp_string("Renamed '", args.file, "' to '", args.new_path, "'");
    add_agent_tool_log(workspace, update_message);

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

    update_message := temp_string("Deleted '", args.file, "'");
    add_agent_tool_log(workspace, update_message);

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
    prefix := temp_string("Searching for files '", args.query, "'");
    begin_agent_tool_log(workspace, prefix);

    output.results = find_files(workspace, args.query, 20);

    suffix := format_string(" - Found % files", allocate, output.results.length);
    full_message := format_string("Searching for files '%' - Found % files", allocate, args.query, output.results.length);
    finish_agent_tool_log(workspace, full_message, suffix);
    free_allocation(suffix.data);
    free_allocation(full_message.data);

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
    prefix := temp_string("Searching for text '", args.query, "'");
    begin_agent_tool_log(workspace, prefix);

    output.results = search_for_text(workspace, args.filter, args.query, 20);

    suffix := format_string(" - Found % results", allocate, output.results.length);
    full_message := format_string("Searching for text '%' - Found % results", allocate, args.query, output.results.length);
    finish_agent_tool_log(workspace, full_message, suffix);
    free_allocation(suffix.data);
    free_allocation(full_message.data);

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
    add_agent_status_message(workspace, args.message);
    return "{\"completed\":true}", false;
}

struct BuildArguments {
    ["Whether to run the release build command instead of the default build command"]
    release: bool;
}

struct BuildOutput {
    ["If the build command succeeded"]
    success: bool;
    ["The exit code returned by the build command"]
    exit_code: int;
    ["The output from running the build command"]
    output: string;
    ["Error message if the build command could not be run"]
    error: string;
}

[tool, "Runs the workspace build_command or release_build_command from localsettings"]
string, bool build(Workspace* workspace, BuildArguments args, BuildOutput output) {
    build_command := workspace.local_settings.build_command;
    if args.release {
        build_command = workspace.local_settings.release_build_command;
        if string_is_empty(build_command) {
            return "{\"success\":false,\"error\":\"release_build_command is not set in localsettings\"}", false;
        }
    }
    else if string_is_empty(build_command) {
        return "{\"success\":false,\"error\":\"build_command is not set in localsettings\"}", false;
    }

    prefix := temp_string("Running build '", build_command, "'");
    begin_agent_tool_log(workspace, prefix);

    started, exit_code, command_output := run_command_capture(build_command, workspace.directory);
    defer if command_output.data != null free_allocation(command_output.data);

    if !started {
        suffix := " - Failed to start";
        full_message := format_string("Running build '%' - Failed to start", allocate, build_command);
        finish_agent_tool_log(workspace, full_message, suffix);
        free_allocation(full_message.data);
        if args.release {
            return "{\"success\":false,\"error\":\"Unable to start release_build_command\"}", false;
        }
        return "{\"success\":false,\"error\":\"Unable to start build_command\"}", false;
    }

    if exit_code == 0 {
        suffix := " - Succeeded";
        full_message := format_string("Running build '%' - Succeeded", allocate, build_command);
        finish_agent_tool_log(workspace, full_message, suffix);
        free_allocation(full_message.data);
    }
    else {
        suffix := format_string(" - Failed (exit code %)", allocate, exit_code);
        full_message := format_string("Running build '%' - Failed (exit code %)", allocate, build_command, exit_code);
        finish_agent_tool_log(workspace, full_message, suffix);
        free_allocation(suffix.data);
        free_allocation(full_message.data);
    }

    output = {
        success = exit_code == 0;
        exit_code = exit_code;
        output = command_output;
    }

    output_json := serialize_json(output);
    return output_json, true;
}

struct LoadSkillArguments {
    ["The name of the skill to load"]
    name: string;
}

struct LoadSkillOutput {
    ["If the skill was able to be loaded"]
    success: bool;
    ["The name of the skill that was loaded"]
    name: string;
    ["The path to the skill directory"]
    directory: string;
    ["The contents of the skill's SKILL.md file"]
    text: string;
    ["Error message if unable to load the skill"]
    error: string;
}

[tool, "Loads the full instructions for an available skill by name", read_only]
string, bool load_skill(Workspace* workspace, LoadSkillArguments args, LoadSkillOutput output) {
    if string_is_empty(args.name) return "{\"success\":false,\"error\":\"Skill name is required\"}", false;

    found, skill_directory, skill_contents := read_skill_contents(workspace, args.name);
    if !found return "{\"success\":false,\"error\":\"Skill not found\"}", false;
    defer free_allocation(skill_contents.data);

    update_message := temp_string("Loaded skill '", args.name, "'");
    add_agent_tool_log(workspace, update_message);

    output = {
        success = true;
        name = args.name;
        directory = skill_directory;
        text = skill_contents;
    }

    output_json := serialize_json(output);
    return output_json, true;
}

string build_available_skills_prompt(Workspace* workspace) {
    directories: Array<string>[2];
    directory_count := get_skill_search_directories(workspace, directories);
    if directory_count == 0 return empty_string;

    skills: Array<SkillMetadata>;
    defer {
        each skill in skills {
            if !string_is_empty(skill.name) free_allocation(skill.name.data);
            if !string_is_empty(skill.description) free_allocation(skill.description.data);
        }
        if skills.length free_allocation(skills.data);
    }

    each i in directory_count {
        skills_directory := directories[i];
        iterator: DirectoryIterator;
        if !start_directory_search(&iterator, skills_directory) continue;

        entry_name: string;
        is_entry_directory: bool;
        while get_next_directory_entry(&iterator, &entry_name, &is_entry_directory) {
            if !is_entry_directory || entry_name == "." || entry_name == ".." continue;

            skill_file_path := temp_string(skills_directory, "/", entry_name, "/SKILL.md");
            if !file_exists(skill_file_path) || is_directory(skill_file_path) continue;

            read_success, file_contents := read_file(skill_file_path, allocate);
            if !read_success continue;

            skill_name, skill_description := parse_skill_frontmatter(file_contents, entry_name);
            if file_contents.data != null free_allocation(file_contents.data);

            if string_is_empty(skill_name) {
                if !string_is_empty(skill_description) free_allocation(skill_description.data);
                continue;
            }

            low: s64 = 0;
            high: s64 = skills.length;
            duplicate := false;
            while low < high {
                middle := low + (high - low) / 2;
                comparison := string_compare(skills[middle].name, skill_name);
                if comparison == 0 {
                    duplicate = true;
                    break;
                }
                else if comparison < 0 {
                    low = middle + 1;
                }
                else {
                    high = middle;
                }
            }

            if duplicate {
                free_allocation(skill_name.data);
                if !string_is_empty(skill_description) free_allocation(skill_description.data);
                continue;
            }

            entry: SkillMetadata = {
                name = skill_name;
                description = skill_description;
            }
            array_insert(&skills, entry, allocate, reallocate);
            insert_index := skills.length - 1;
            while insert_index > low {
                skills[insert_index] = skills[insert_index - 1];
                insert_index--;
            }
            skills[low] = entry;
        }

        finish_directory_search(&iterator);
    }

    if skills.length == 0 return empty_string;

    header := "Available skills (call load_skill with the skill name when a skill is relevant to the task):\n"; #const
    total_length: u64 = header.length;
    each skill, i in skills {
        total_length += 2 + skill.name.length; // "- <name>"
        if !string_is_empty(skill.description) {
            total_length += 2 + skill.description.length; // ": <description>"
        }
        if i + 1 < skills.length {
            total_length += 1; // "\n"
        }
    }

    output_buffer := cast(u8*, allocate(total_length));
    offset: u64 = 0;
    memory_copy(output_buffer, header.data, header.length);
    offset += header.length;

    each skill, i in skills {
        output_buffer[offset++] = '-';
        output_buffer[offset++] = ' ';
        memory_copy(output_buffer + offset, skill.name.data, skill.name.length);
        offset += skill.name.length;

        if !string_is_empty(skill.description) {
            output_buffer[offset++] = ':';
            output_buffer[offset++] = ' ';
            memory_copy(output_buffer + offset, skill.description.data, skill.description.length);
            offset += skill.description.length;
        }

        if i + 1 < skills.length {
            output_buffer[offset++] = '\n';
        }
    }

    result: string = { length = offset; data = output_buffer; }
    return result;
}

#private

struct SkillMetadata {
    name: string;
    description: string;
}

int get_skill_search_directories(Workspace* workspace, Array<string> directories) #inline {
    count := 0;
    if !string_is_empty(workspace.directory) {
        directories[count++] = temp_string(workspace.directory, "/.agents/skills");
    }
    if !string_is_empty(home_directory) {
        directories[count++] = temp_string(home_directory, "/.agents/skills");
    }
    return count;
}

bool is_valid_skill_directory_name(string name) {
    if string_is_empty(name) return false;
    if name == "." || name == ".." return false;

    each i in name.length {
        char := name[i];
        if char == 0 || char == '/' || char == '\\' || char == ':' return false;
    }

    return true;
}

bool, string, string read_skill_contents(Workspace* workspace, string requested_name) {
    directories: Array<string>[2];
    directory_count := get_skill_search_directories(workspace, directories);
    if directory_count == 0 return false, empty_string, empty_string;

    can_check_direct := is_valid_skill_directory_name(requested_name);

    each i in directory_count {
        skills_directory := directories[i];

        if can_check_direct {
            direct_directory := temp_string(skills_directory, "/", requested_name);
            direct_file_path := temp_string(direct_directory, "/SKILL.md");
            if file_exists(direct_file_path) && !is_directory(direct_file_path) {
                found, file_contents := read_file(direct_file_path, allocate);
                if found {
                    return true, direct_directory, file_contents;
                }
            }
        }

        iterator: DirectoryIterator;
        if !start_directory_search(&iterator, skills_directory) continue;

        entry_name: string;
        is_entry_directory: bool;
        while get_next_directory_entry(&iterator, &entry_name, &is_entry_directory) {
            if !is_entry_directory || entry_name == "." || entry_name == ".." continue;

            skill_directory := temp_string(skills_directory, "/", entry_name);
            skill_file_path := temp_string(skill_directory, "/SKILL.md");
            if !file_exists(skill_file_path) || is_directory(skill_file_path) continue;

            found, file_contents := read_file(skill_file_path, allocate);
            if !found continue;

            skill_name, skill_description := parse_skill_frontmatter(file_contents, entry_name);
            matched := skill_name == requested_name;

            if !string_is_empty(skill_name) free_allocation(skill_name.data);
            if !string_is_empty(skill_description) free_allocation(skill_description.data);

            if matched {
                finish_directory_search(&iterator);
                return true, skill_directory, file_contents;
            }

            if file_contents.data != null free_allocation(file_contents.data);
        }

        finish_directory_search(&iterator);
    }

    return false, empty_string, empty_string;
}

string trim_skill_value(string value) {
    start: u64 = 0;
    end := value.length;

    while start < end && is_whitespace(value[start]) {
        start++;
    }
    while end > start && is_whitespace(value[end - 1]) {
        end--;
    }

    trimmed: string = { length = end - start; data = value.data + start; }
    if trimmed.length >= 2 {
        first := trimmed[0];
        last := trimmed[trimmed.length - 1];
        if (first == '"' && last == '"') || (first == '\'' && last == '\'') {
            trimmed.data += 1;
            trimmed.length -= 2;
        }
    }

    return trimmed;
}

string, string parse_skill_frontmatter(string file_contents, string fallback_name) {
    parsed_name := empty_string;
    parsed_description := empty_string;

    pos: u64 = 0;
    if file_contents.length >= 3 && file_contents[0] == 0xEF && file_contents[1] == 0xBB && file_contents[2] == 0xBF {
        pos = 3;
    }

    first_line_end := pos;
    while first_line_end < file_contents.length && file_contents[first_line_end] != '\n' {
        first_line_end++;
    }
    first_line: string = { length = first_line_end - pos; data = file_contents.data + pos; }
    if trim_skill_value(first_line) == "---" {
        pos = first_line_end;
        if pos < file_contents.length && file_contents[pos] == '\n' pos++;

        reading_multiline_description := false;
        multiline_description: Array<u8>;
        multiline_description_length: u64 = 0;
        defer if multiline_description.length free_allocation(multiline_description.data);

        while pos < file_contents.length {
            line_start := pos;
            while pos < file_contents.length && file_contents[pos] != '\n' {
                pos++;
            }
            line_end := pos;
            if line_end > line_start && file_contents[line_end - 1] == '\r' {
                line_end--;
            }
            if pos < file_contents.length && file_contents[pos] == '\n' {
                pos++;
            }

            line: string = { length = line_end - line_start; data = file_contents.data + line_start; }
            trimmed_line := trim_skill_value(line);
            if trimmed_line == "---" || trimmed_line == "..." {
                break;
            }

            if reading_multiline_description {
                if line.length > 0 && (line[0] == ' ' || line[0] == '\t') {
                    if !string_is_empty(trimmed_line) {
                        extra := trimmed_line.length;
                        if multiline_description_length > 0 extra += 1;
                        needed := multiline_description_length + extra;
                        if multiline_description.length < needed {
                            new_size := (needed / 256 + 1) * 256;
                            resize_buffer(&multiline_description, new_size);
                        }
                        if multiline_description_length > 0 {
                            multiline_description[multiline_description_length++] = ' ';
                        }
                        memory_copy(multiline_description.data + multiline_description_length, trimmed_line.data, trimmed_line.length);
                        multiline_description_length += trimmed_line.length;
                    }
                    continue;
                }
                else {
                    reading_multiline_description = false;
                }
            }

            if starts_with(line, "name:") {
                raw_value: string = { length = line.length - 5; data = line.data + 5; }
                value := trim_skill_value(raw_value);
                if !string_is_empty(value) {
                    if !string_is_empty(parsed_name) free_allocation(parsed_name.data);
                    parsed_name = copy_string(value);
                }
            }
            else if starts_with(line, "description:") {
                raw_value: string = { length = line.length - 12; data = line.data + 12; }
                value := trim_skill_value(raw_value);
                if string_is_empty(value) || value == ">" || value == "|" || value == ">-" || value == "|-" {
                    reading_multiline_description = true;
                    multiline_description_length = 0;
                }
                else {
                    if !string_is_empty(parsed_description) free_allocation(parsed_description.data);
                    parsed_description = copy_string(value);
                }
            }
        }

        if string_is_empty(parsed_description) && multiline_description_length > 0 {
            description_view: string = { length = multiline_description_length; data = multiline_description.data; }
            parsed_description = copy_string(description_view);
        }
    }

    if string_is_empty(parsed_name) && !string_is_empty(fallback_name) {
        parsed_name = copy_string(fallback_name);
    }

    return parsed_name, parsed_description;
}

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

clamp_buffer_window_chain(BufferWindow* window, Buffer* buffer) {
    while window {
        if window.buffer == buffer {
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
    if buffer == null return;

    clamp_buffer_window_chain(workspace.left_window.buffer_window, buffer);
    clamp_buffer_window_chain(workspace.right_window.buffer_window, buffer);
}

clear_deleted_workspace_buffer(Workspace* workspace, string relative_path) {
    buffer := find_workspace_buffer(workspace, relative_path);
    if buffer != null {
        lock_buffer_write(buffer);
        if !buffer.closed {
            reset_buffer_contents(buffer);
            clamp_workspace_buffer_windows(workspace, buffer);
        }
        unlock_buffer_write(buffer);
    }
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
