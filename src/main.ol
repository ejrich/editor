#import atomic
#import "agent.ol"
#import "buffers.ol"
#import "changes.ol"
#import "clipboard.ol"
#import "control.ol"
#import "commands.ol"
#import "debugger.ol"
#import "diff.ol"
#import "events.ol"
#import "exceptions.ol"
#import "graphics.ol"
#import "jumps.ol"
#import "keybinds.ol"
#import "list.ol"
#import "local_settings.ol"
#import "memory.ol"
#import "run.ol"
#import "search.ol"
#import "settings.ol"
#import "simd.ol"
#import "source_control.ol"
#import "syntax.ol"
#import "terminal.ol"
#import "text.ol"
#import "thread_pool.ol"
#import "utf8.ol"
#import "window.ol"
#import "workspaces.ol"

main() {
    init_subsystems();

    args := get_command_line_arguments();
    if args.length {
        each input_file in get_command_line_arguments() {
            open_file_buffer(input_file, true);
        }
    }
    else {
        workspace := get_workspace();
        if workspace.directory != home_directory {
            open_files_list();
        }
    }

    trigger_window_update();

    frequency := cast(float, get_performance_frequency());
    start := get_performance_counter();
    frame, frames_accumulated := 0;
    window_shown := false;

    average_frame_time := 0.1;
    time_accumulated := 0.0;

    while running {
        end := get_performance_counter();
        time_step := (end - start) / frequency;
        start = end;

        reset_temp_buffer();

        handle_inputs();

        time_accumulated += time_step;
        frames_accumulated++;
        if time_accumulated > 0.1 {
            average_frame_time = time_accumulated / frames_accumulated;

            time_accumulated = 0.0;
            frames_accumulated = 0;
        }

        #if DEVELOPER && SHADER_HOT_RELOADING {
            frame = (frame + 1) % 20;
            if frame == 0 reload_updated_shaders();
        }

        // Render buffers
        if set_current_command_buffer() {
            begin_ui_render_pass();

            draw_workspaces();

            if !draw_list() {
                if !draw_diff_view() {
                    draw_buffers();
                }
            }

            draw_performance_stats(average_frame_time, frequency);
            flush_font_texture_updates();
            submit_frame();

            if !window_shown {
                show_window();
                window_shown = true;
            }
        }
    }

    deinit_subsystems();
}

draw_performance_stats(float average_frame_time, float frequency) {
    if show_performance_stats {
        fps := 1 / average_frame_time;

        buffer: Array<u8>[50];
        string_buffer: StringBuffer = { buffer = buffer; }
        write_float(&string_buffer, float_format(fps, 1));
        add_to_string_buffer(&string_buffer, " FPS");
        fps_string: string = { length = string_buffer.length; data = buffer.data; }

        text_color: Vector4 = { x = 1.0; y = 1.0; z = 1.0; w = 1.0; }
        background_color: Vector4;
        render_text(fps_string, 20, 0.99, 0.95, text_color, background_color, TextAlignment.Right);

        #if PROFILE {
            if show_profiling_data return;

            execution_times: Array<int> = [0, 0, 0, 0, 0]
            each data, i in profiling_data {
                if data.execution_time {
                    index := 0;
                    while index < 5 {
                        compare := profiling_data[execution_times[index]];
                        if data.execution_time > compare.execution_time {
                            end_index := 4;
                            while end_index > index {
                                execution_times[end_index] = execution_times[end_index - 1];
                                end_index--;
                            }
                            execution_times[index] = i;
                            break;
                        }

                        index++;
                    }
                }
            }

            x := 0.99;
            y := 0.90;
            each t in execution_times {
                y -= 0.05;

                data := profiling_data[t];
                s := format_string("% - % times, % seconds", temp_allocate, function_names[t], data.times_called, data.execution_time / frequency);
                render_text(s, 20, x, y, text_color, background_color, TextAlignment.Right);
            }
        }
    }

    #if PROFILE reset_profiling_data();
}

toggle_performance_stats(bool profiling) {
    if profiling {
        show_profiling_data = !show_profiling_data;
    }
    else {
        show_performance_stats = !show_performance_stats;
    }
}

signal_shutdown() {
    running = false;
}

// Takes in a list of strings and allocates the data in a single block
void* allocate_strings(bool null_terminate = false, Params<string*> strings) {
    length: u64;
    each str in strings {
        length += str.length;
    }

    if null_terminate {
        length++;
    }

    if length == 0 {
        each str in strings {
            str.data = null;
        }
        return null;
    }

    pointer := allocate(length);
    i: s64;
    each str in strings {
        memory_copy(pointer + i, str.data, str.length);
        str.data = pointer + i;
        i += str.length;
    }

    return pointer;
}

string copy_string(string value) {
    allocate_strings(&value);
    return value;
}

bool string_contains(string value, string sub_value, bool case_sensitive = true) {
    if sub_value.length == 0 return true;
    if sub_value.length > value.length return false;
    if case_sensitive {
        if sub_value.length == value.length return value == sub_value;
        return simd_find_substring(value.data, cast(u64, value.length), sub_value.data, cast(u64, sub_value.length)) >= 0;
    }

    lower_sub_buffer: Array<u8>[sub_value.length];
    each i in sub_value.length {
        lower_sub_buffer[i] = to_lowercase(sub_value[i]);
    }
    return simd_find_substring_case_insensitive(value.data, cast(u64, value.length), lower_sub_buffer.data, cast(u64, sub_value.length)) >= 0;
}

u8 to_lowercase(u8 char) {
    if char >= 'A' && char <= 'Z' return char + 0x20;
    return char;
}

Array<string> split_string(string value, u8 delimeter = '\n') #inline {
    lines := 1;
    each i in value.length {
        if value[i] == delimeter {
            lines++;
        }
    }

    value_lines: Array<string>[lines];
    if lines == 1 {
        value_lines[0] = value;
    }
    else {
        index := 0;
        str: string = { data = value.data; }
        each i in value.length {
            if value[i] == delimeter {
                value_lines[index++] = str;
                str = { length = 0; data = value.data + i + 1; }
            }
            else {
                str.length++;
            }
        }
        value_lines[index++] = str;
    }

    return value_lines;
}

string create_empty_string(u32 length) #inline {
    string_data: Array<u8>[length];
    str: string = { length = length; data = string_data.data; }
    each i in length {
        str[i] = ' ';
    }

    return str;
}

s32 clamp(s32 value, s32 min, s32 max) {
    if value < min return min;
    if value > max return max;
    return value;
}

float clamp(float value, float min, float max) {
    if value < min return min;
    if value > max return max;
    return value;
}

u32 max(Params<int> values) {
    max: u32;
    each value in values {
        if value > max {
            max = value;
        }
    }

    return max;
}

string get_program_directory() {
    if program_directory.length == 0 {
        path_length := 4096; #const
        executable_path: CArray<u8>[path_length];
        #if os == OS.Linux {
            self_path := "/proc/self/exe"; #const
            bytes := readlink(self_path.data, &executable_path, path_length - 1);

            each i in 1..bytes-1 {
                if executable_path[i] == '/' {
                    program_directory.length = i;
                }
            }
        }
        else #if os == OS.Windows {
            bytes := GetModuleFileNameA(null, &executable_path, path_length);

            length := 0;
            each i in 1..bytes-1 {
                if executable_path[i] == '\\' {
                    program_directory.length = i;
                }
            }
        }

        program_directory.data = &executable_path;
        allocate_strings(&program_directory);
    }

    return program_directory;
}

set_directory(string directory) {
    directory = temp_string(directory); // Null terminate

    #if os == OS.Linux {
        chdir(directory.data);
    }
    #if os == OS.Windows {
        SetCurrentDirectoryA(directory);
    }
}

string get_working_directory() {
    directory: string;
    #if os == OS.Windows {
        directory.length = GetCurrentDirectoryA(0, null);
        directory.data = allocate(directory.length + 1);
        directory.length = GetCurrentDirectoryA(directory.length, directory.data);
    }
    #if os == OS.Linux {
        buffer: CArray<u8>[1000];
        getcwd(&buffer, buffer.length);
        directory = convert_c_string(&buffer);
        allocate_strings(true, &directory);
    }

    return directory;
}

home_directory: string;

#private

running := true;

show_performance_stats := false;
show_profiling_data := false;

program_directory: string;

init_subsystems() {
    init_exception_handler();
    init_memory();
    init_simd();
    get_home_directory();
    init_logging();
    init_workspaces();
    init_display();
    load_settings();
    load_keybinds();

    create_window();
    init_thread_pool();
    init_agent();
    init_clipboard();
    init_graphics();
    init_text();
    init_search();
    init_source_control();
}

deinit_subsystems() {
    wait_for_graphics_idle();

    write_keybinds();
    write_settings();
    deinit_text();
    deinit_graphics();
    deinit_agent();

    close_window();
    deallocate_arenas();

    deinit_logging();
}

get_home_directory() {
    home_directory = get_environment_variable(home_environment_variable, allocate);
    while home_directory.length > 1 && (home_directory[home_directory.length - 1] == '/' || home_directory[home_directory.length - 1] == '\\') {
        home_directory.length--;
    }
}
