#import openssl
#import "json.ol"
#import "tools.ol"

init_agent() {
    create_semaphore(&sessions_mutex, initial_value = 1);
    queue_work(load_models_job);
}

deinit_agent() {
    if ssl_initialized {
        SSL_CTX_free(ssl_context);
    }
}

agent_settings: Array<AgentSettings>;

struct AgentSettings {
    url: string;
    token: string;
    type: AgentType;
}

enum AgentType {
    OpenAI = 1;
    Google;
    // @Future Implement these APIs
    Anthropic;
}

models: Array<AgentModel>;
models_loaded := false;

struct AgentModel {
    api: u32;
    name: string;
}

open_models_list() {
    change_model_filter(empty_string);
    start_list_mode("Models", get_models, get_model_count, null, change_model_filter, null, select_model);
}

open_sessions_list() {
    load_sessions_list();
    change_session_filter(empty_string);
    start_list_mode("Sessions", get_sessions, get_session_count, load_session_preview, change_session_filter, null, select_session, cleanup = cleanup_sessions);
}

bool is_agent_request_in_progress(Workspace* workspace) {
    return workspace.agent_data.request_in_progress;
}

struct AgentData {
    buffer: Buffer = { title = get_agent_title; }
    buffer_window: BufferWindow;
    model: int = -1;
    provider_index: int = -1;
    socket: Socket;
    ssl: SSL*;
    request_body_buffer: Array<u8>;
    request_buffer: Array<u8>;
    response_buffer: Array<u8>;
    mode: AgentMode;
    status: AgentStatus;
    display_thinking: bool;
    request_in_progress: bool;
    session_id: string;
    previous_response_id: string;
    title: string;
    messages: Array<AgentMessage>;
    last_buffer_message_type: AgentMessageType;
    context: u32;
    cancel: bool;
    request_mutex: Semaphore;
}

enum AgentMode {
    Implement;
    Research;
    Suggest;
}

struct AgentMessage {
    type: AgentMessageType;
    text: string;
}

enum AgentMessageType {
    User = 1;
    Thinking;
    Response;
    Tool;
}

reset_agent_data(Workspace* workspace) {
    if !string_is_empty(workspace.agent_data.session_id) {
        free_allocation(workspace.agent_data.session_id.data);
        workspace.agent_data.session_id = empty_string;
    }

    if !string_is_empty(workspace.agent_data.previous_response_id) {
        free_allocation(workspace.agent_data.previous_response_id.data);
        workspace.agent_data.previous_response_id = empty_string;
    }

    if !string_is_empty(workspace.agent_data.title) {
        free_allocation(workspace.agent_data.title.data);
        workspace.agent_data.title = empty_string;
    }

    close_and_clear_socket(workspace, workspace.agent_data.ssl != null);

    if workspace.agent_data.messages.length {
        each message in workspace.agent_data.messages {
            if !string_is_empty(message.text) {
                free_allocation(message.text.data);
            }
        }
        free_allocation(workspace.agent_data.messages.data);
        workspace.agent_data.messages.length = 0;
        workspace.agent_data.messages.data = null;
    }

    workspace.agent_data = {
        provider_index = -1;
        last_buffer_message_type = cast(AgentMessageType, 0);
        context = 0;
        status = AgentStatus.Ready;
        request_in_progress = false;
        buffer = {
            write_start_line = 0;
            read_only = false;
        }
    }
    clear_buffer_changes(&workspace.agent_data.buffer);
    clear_buffer_and_window(&workspace.agent_data.buffer, &workspace.agent_data.buffer_window);
}

enum AgentStatus : u8 {
    Ready;
    UnableToConnect;
    Disconnected;
    Pending;
    Thinking;
    ThinkingComplete;
    Outputting;
    FunctionCall;
    Cancelled;
    Done;
    UrlNotConfigured;
}

bool send_agent_buffer_message() {
    buffer_window, buffer := get_current_window_and_buffer();
    workspace := get_workspace();
    if buffer != &workspace.agent_data.buffer return false;

    if buffer.read_only return true;

    model_index := workspace.agent_data.model;
    if model_index < 0 || model_index >= models.length || !models_loaded return true;
    if !is_model_allowed_for_workspace(workspace, models[model_index]) return true;

    if edit_mode == EditMode.Insert || edit_mode == EditMode.BlockInsert {
        end_insert_mode();
    }
    edit_mode = EditMode.Normal;

    message := record_change_lines(buffer, buffer.write_start_line, buffer.line_count - 1);
    has_content := false;
    each i in message.length {
        if !is_whitespace(message[i]) {
            has_content = true;
            break;
        }
    }

    if !has_content {
        if message.length free_allocation(message.data);
        return true;
    }

    line := get_buffer_line(buffer, buffer.write_start_line);
    each _ in buffer.write_start_line..buffer.line_count - 1 {
        if line == null break;
        line.flags = BufferLineFlags.Message;
        line = line.next;
    }

    workspace.agent_data.last_buffer_message_type = AgentMessageType.User;
    ensure_agent_buffer_separator(workspace);
    buffer.read_only = true;
    workspace.agent_data.request_in_progress = true;
    clear_buffer_changes(buffer);

    data: JobData;
    data.multiple = {
        value1 = message;
        value2 = workspace;
    }
    queue_work(send_agent_message, data);

    return true;
}

send_agent_message(int thread, JobData data) {
    defer trigger_window_update();

    message := data.multiple.value1;
    workspace := cast(Workspace*, data.multiple.value2);
    defer free_allocation(message.data);

    semaphore_wait(&workspace.agent_data.request_mutex);
    defer semaphore_release(&workspace.agent_data.request_mutex);
    defer workspace.agent_data.request_in_progress = false;

    model_index := workspace.agent_data.model;
    if model_index < 0 || model_index >= models.length || !models_loaded {
        workspace.agent_data.buffer.read_only = false;
        return;
    }

    workspace.agent_data.buffer.read_only = true;
    workspace.agent_data.request_in_progress = true;
    clear_buffer_changes(&workspace.agent_data.buffer);
    defer {
        ensure_agent_buffer_separator(workspace);
        workspace.agent_data.buffer.write_start_line = workspace.agent_data.buffer.line_count - 1;
        workspace.agent_data.buffer.read_only = false;
    }

    workspace.agent_data.status = AgentStatus.Ready;

    model := models[model_index];
    model_settings := agent_settings[model.api];
    if !is_model_allowed_for_workspace(workspace, model) {
        return;
    }
    use_ssl, domain, port := parse_url(model_settings.url);

    initial_context := empty_string;
    if string_is_empty(workspace.agent_data.previous_response_id) {
        initial_context = build_initial_agent_context(workspace);
    }

    request_text := build_agent_request(workspace, model, domain, workspace.agent_data.previous_response_id, message, initial_context);

    if !string_is_empty(initial_context) {
        free_allocation(initial_context.data);
    }

    if string_is_empty(request_text) {
        return;
    }

    if !send_agent_request(workspace, use_ssl, domain, port, request_text) {
        return;
    }

    if workspace.agent_data.provider_index < 0 {
        workspace.agent_data.provider_index = model.api;
    }

    add_agent_message(workspace, AgentMessageType.User, message);

    workspace.agent_data.status = AgentStatus.Pending;
    trigger_window_update();

    response_parsed := false;
    receiving_chunks := false;
    server_closing := false;
    retried := false;
    carry := 0;
    desired_buffer_size := 0;

    response_state: AgentResponseState;

    while workspace.agent_data.status != AgentStatus.Cancelled {
        if carry == workspace.agent_data.response_buffer.length {
            resize_buffer(&workspace.agent_data.response_buffer, carry + 1000);
        }
        else if desired_buffer_size > workspace.agent_data.response_buffer.length {
            resize_buffer(&workspace.agent_data.response_buffer, desired_buffer_size);
            desired_buffer_size = 0;
        }

        received: bool;
        length: u64;
        if use_ssl {
            received, length = socket_receive_ssl(workspace.agent_data.ssl, workspace.agent_data.response_buffer.data + carry, workspace.agent_data.response_buffer.length - carry);
        }
        else {
            length_s32: s32;
            received, length_s32 = socket_receive(workspace.agent_data.socket, workspace.agent_data.response_buffer.data + carry, workspace.agent_data.response_buffer.length - carry);
            if length_s32 <= 0 {
                received = false;
                length = 0;
            }
            else {
                length = length_s32;
            }
        }

        if !received || length == 0 {
            // Reconnect and resend once if the socket was closed before receiving a response
            if !response_parsed && !retried {
                retried = true;
                if !send_agent_request(workspace, use_ssl, domain, port, request_text, true) {
                    reset_response_state(&response_state);
                    return;
                }
                workspace.agent_data.status = AgentStatus.Pending;
                trigger_window_update();
                carry = 0;
                continue;
            }

            reset_response_state(&response_state);
            close_and_clear_socket(workspace, use_ssl);
            workspace.agent_data.status = AgentStatus.Disconnected;
            return;
        }

        if workspace.agent_data.status == AgentStatus.Cancelled break;

        response: string = { length = length + carry; data = workspace.agent_data.response_buffer.data; }

        if !response_parsed {
            valid, index, http_response := parse_http_response(response);
            if valid {
                response_parsed = true;
                carry = 0;
                server_closing = http_response.connection == HTTPConnection.Close;
                if http_response.status_code != HTTPStatusCode.Ok {
                    log("Agent HTTP error: %\n", http_response.status_code);
                }

                if http_response.transfer_encoding == "chunked" {
                    receiving_chunks = true;
                    response = { length = response.length - index; data = response.data + index; }
                }
                else {
                    parse_agent_response(workspace, model_settings.type, http_response.body, &response_state);
                }
            }
            else {
                carry = response.length;
            }
        }

        has_end_chunk := false;
        if receiving_chunks {
            i := 0;
            while i < response.length {
                if workspace.agent_data.status == AgentStatus.Cancelled break;

                valid, index, chunk_size := http_get_chunk_size(response, i);
                if !valid || chunk_size > response.length || index + chunk_size + 2 > response.length {
                    carry = response.length - i;
                    memory_copy(workspace.agent_data.response_buffer.data, response.data + i, carry);

                    needed := index - i + chunk_size + 2;
                    if workspace.agent_data.response_buffer.length < needed {
                        desired_buffer_size = (needed / 1000 + 1) * 1000;
                    }
                    break;
                }

                carry = 0;
                i = index;

                if chunk_size {
                    chunk: string = { length = chunk_size; data = response.data + i; }
                    parse_agent_stream_chunk(workspace, model_settings.type, chunk, &response_state);
                    i += chunk_size + 2;
                }
                else {
                    has_end_chunk = true;
                    break;
                }
            }
        }

        if (receiving_chunks && has_end_chunk) || (!receiving_chunks && response_parsed) {
            if server_closing {
                close_and_clear_socket(workspace, use_ssl);
                server_closing = false;
            }

            if response_state.function_calls.length {
                flush_pending_message(workspace, &response_state);
                request_text = handle_function_calls(workspace, model, domain, response_state.response_id, response_state.function_calls);
                reset_response_state(&response_state);

                if string_is_empty(request_text) || !send_agent_request(workspace, use_ssl, domain, port, request_text) {
                    return;
                }

                workspace.agent_data.status = AgentStatus.Pending;
                trigger_window_update();
                receiving_chunks = false;
                response_parsed = false;
                retried = false;
                carry = 0;
            }
            else {
                break;
            }
        }
    }

    if workspace.agent_data.status == AgentStatus.Cancelled {
        reset_response_state(&response_state);
        close_and_clear_socket(workspace, use_ssl);
        return;
    }

    flush_pending_message(workspace, &response_state);

    if !string_is_empty(workspace.agent_data.previous_response_id) {
        free_allocation(workspace.agent_data.previous_response_id.data);
    }

    response_id := response_state.response_id;
    response_state.response_id = empty_string;
    reset_response_state(&response_state);

    workspace.agent_data = {
        previous_response_id = response_id;
        status = AgentStatus.Done;
    }

    save_agent_state(workspace);
}

add_agent_buffer_new_lines(Workspace* workspace, u32 count) {
    original_line := workspace.agent_data.buffer_window.line;
    original_line_count := workspace.agent_data.buffer.line_count;

    buffer := &workspace.agent_data.buffer;
    end_line := get_buffer_line(buffer, buffer.line_count - 1);
    each i in count {
        end_line = add_new_line(null, buffer, end_line, false, false);
    }

    calculate_line_digits(buffer);
    adjust_agent_window(workspace, end_line, original_line, original_line_count);
}

ensure_agent_buffer_new_line(Workspace* workspace) {
    buffer := &workspace.agent_data.buffer;
    end_line := get_buffer_line(buffer, buffer.line_count - 1);
    if end_line.length > 0 {
        add_agent_buffer_new_lines(workspace, 1);
    }
}

ensure_agent_buffer_separator(Workspace* workspace) {
    buffer := &workspace.agent_data.buffer;
    end_line := get_buffer_line(buffer, buffer.line_count - 1);
    if end_line.length > 0 {
        add_agent_buffer_new_lines(workspace, 2);
    }
    else if end_line.previous != null && end_line.previous.length > 0 {
        end_line.flags = BufferLineFlags.None;
        add_agent_buffer_new_lines(workspace, 1);
    }
}

prepare_agent_buffer_for_message(Workspace* workspace, AgentMessageType message_type) {
    if workspace.agent_data.last_buffer_message_type != cast(AgentMessageType, 0) {
        if workspace.agent_data.last_buffer_message_type == AgentMessageType.Tool && message_type == AgentMessageType.Tool {
            ensure_agent_buffer_new_line(workspace);
        }
        else if workspace.agent_data.last_buffer_message_type != message_type {
            ensure_agent_buffer_separator(workspace);
        }
    }
    workspace.agent_data.last_buffer_message_type = message_type;
}

add_agent_tool_log(Workspace* workspace, string text) {
    if string_is_empty(text) return;
    prepare_agent_buffer_for_message(workspace, AgentMessageType.Tool);
    add_to_agent_buffer(workspace, text);
    add_agent_message(workspace, AgentMessageType.Tool, text);
}

begin_agent_tool_log(Workspace* workspace, string prefix) {
    if string_is_empty(prefix) return;
    prepare_agent_buffer_for_message(workspace, AgentMessageType.Tool);
    add_to_agent_buffer(workspace, prefix);
}

finish_agent_tool_log(Workspace* workspace, string full_message, string suffix) {
    if !string_is_empty(suffix) {
        add_to_agent_buffer(workspace, suffix);
    }
    if !string_is_empty(full_message) {
        add_agent_message(workspace, AgentMessageType.Tool, full_message);
    }
}

add_agent_status_message(Workspace* workspace, string text) {
    if string_is_empty(text) return;
    prepare_agent_buffer_for_message(workspace, AgentMessageType.Response);
    add_to_agent_buffer(workspace, text);
    add_agent_message(workspace, AgentMessageType.Response, text);
    ensure_agent_buffer_separator(workspace);
}

add_to_agent_buffer(Workspace* workspace, string text, BufferLineFlags flags = BufferLineFlags.None) {
    original_line := workspace.agent_data.buffer_window.line;
    original_line_count := workspace.agent_data.buffer.line_count;

    line := add_text_to_end_of_buffer(&workspace.agent_data.buffer, text, false, flags);

    adjust_agent_window(workspace, line, original_line, original_line_count);
}


// OpenAI Contracts
struct OpenAIModelResponse {
    object: string;
    data: Array<OpenAIModel>;
}

struct OpenAIModel {
    id: string;
    object: string;
    created: u64;
    owned_by: string;
    shutdown_date: string;
}

struct OpenAIResponseRequest {
    model: string;
    input: string;
    [json_field, input]
    input_array: Array<OpenAIResponseOutput>;
    instructions: string;
    // max_output_tokens: u32;
    // max_tool_calls: u32;
    previous_response_id: string;
    reasoning: OpenAIResponseRequestReasoning;
    stream: bool;
    tool_choice: OpenAIResponseRequestToolChoice;
    tools: Array<ToolSchema>;
}

struct OpenAIResponseRequestReasoning {
    effort: OpenAIResponseRequestReasoningEffort;
}

enum OpenAIResponseRequestReasoningEffort {
    none = 1;
    minimal;
    low;
    medium;
    high;
    xhigh;
    max;
}

enum OpenAIResponseRequestToolChoice {
    none = 1;
    auto;
    required;
}

struct OpenAIResponse {
    id: string;
    created_at: u64;
    error: OpenAIResponseError;
    model: string;
    output: Array<OpenAIResponseOutput>;
    top_p: float;
    completed_at: u64;
    max_output_tokens: u32;
    max_tool_calls: u32;
    status: OpenAIResponseStatus;
    usage: OpenAIResponseUsage;
}

struct OpenAIResponseWithoutOutput {
    id: string;
    error: OpenAIResponseError;
    model: string;
    top_p: float;
    completed_at: u64;
    max_output_tokens: u32;
    max_tool_calls: u32;
    status: OpenAIResponseStatus;
    usage: OpenAIResponseUsage;
}

struct OpenAIResponseError {
    code: string;
    message: string;
}

struct OpenAIResponseOutput {
    id: string;
    type: OpenAIResponseOutputType;
    role: string;
    status: OpenAIResponseOutputStatus;

    // Message fields
    content: Array<OpenAIResponseOutputContent>;

    // Function call fields
    name: string;
    call_id: string;
    arguments: string;

    // Function call output fields
    output: string;
}

enum OpenAIResponseOutputType {
    message = 1;
    reasoning;
    function_call;
    function_call_output;
}

enum OpenAIResponseOutputStatus {
    in_progress = 1;
    completed;
    incomplete;
}

enum OpenAIResponseStatus {
    in_progress = 1;
    queued;
    failed;
    cancelled;
    incomplete;
    completed;
}

struct OpenAIResponseOutputContent {
    type: OpenAIResponseOutputContentType;
    text: string;
}

enum OpenAIResponseOutputContentType {
    output_text = 1;
    reasoning_text;
    input_text;
}

struct OpenAIResponseUsage {
    input_tokens: u32;
    input_token_details: OpenAIResponseUsageInputDetails;
    output_tokens: u32;
    output_token_details: OpenAIResponseUsageOutputDetails;
    total_tokens: u32;
}

struct OpenAIResponseUsageInputDetails {
    cached_tokens: u32;
    cache_write_tokens: u32;
}

struct OpenAIResponseUsageOutputDetails {
    reasoning_tokens: u32;
}

enum OpenAIResponseEvent {
    None;
    Created;
    InProgress;
    OutputItemAdded;
    OutputItemDone;
    ContentPartAdded;
    ContentPartDone;
    ReasoningTextDelta;
    ReasoningTextDone;
    OutputTextDelta;
    OutputTextDone;
    FunctionCallArgumentsDone;
    Completed;
}

struct OpenAIResponseEventData {
    type: string;
    response: OpenAIResponseWithoutOutput;
    item: OpenAIResponseOutput;
    item_id: string;
    output_index: u32;
    content_index: u32;
    delta: string;
    arguments: string;
    call_id: string;
    name: string;
    sequence_number: u32;
}


// Google Contracts
struct GoogleModelResponse {
    models: Array<GoogleModel>;
    nextPageToken: string;
}

struct GoogleModel {
    name: string;
    baseModelId: string;
    version: string;
    displayName: string;
    description: string;
    inputTokenLimit: u32;
    outputTokenLimit: u32;
    supportedGenerationMethods: Array<string>;
    temperature: float;
    maxTemperature: float;
    topP: float;
    topK: u32;
    thinking: bool;
}

struct GoogleInteractionRequest {
    model: string;
    input: string;
    [json_field, input]
    input_steps: Array<GoogleInteractionStep>;
    [json_field, input]
    input_contents: Array<GoogleInteractionContent>;
    [json_field, input]
    input_text_contents: Array<GoogleInteractionTextContent>;
    [json_field, input]
    input_turns: Array<GoogleInteractionTurn>;
    system_instruction: string;
    previous_interaction_id: string;
    generation_config: GoogleInteractionGenerationConfig;
    tools: Array<ToolSchema>;
    stream: bool;
    store := true;
    background: bool;
}

struct GoogleInteractionGenerationConfig {
    // temperature: float;
    // top_p: float;
    // seed: s32;
    // max_output_tokens: u32;
    stop_sequences: Array<string>;
    thinking_level: GoogleInteractionThinkingLevel;
    thinking_summaries: GoogleInteractionThinkingSummaries;
    tool_choice: GoogleInteractionToolChoice;
    response_mime_type: string;
}

enum GoogleInteractionThinkingLevel {
    minimal = 1;
    low;
    medium;
    high;
    xhigh;
}

enum GoogleInteractionThinkingSummaries {
    auto = 1;
    none;
}

enum GoogleInteractionToolChoice {
    auto = 1;
    any;
    none;
    validated;
}

struct GoogleInteractionTurn {
    role: GoogleInteractionRole;
    content: string;
    [json_field, content]
    content_array: Array<GoogleInteractionContent>;
}

enum GoogleInteractionRole {
    user = 1;
    model;
}

struct GoogleInteraction {
    id: string;
    object: string;
    model: string;
    agent: string;
    status: GoogleInteractionStatus;
    created: string;
    updated: string;
    role: string;
    previous_interaction_id: string;
    outputs: Array<GoogleInteractionContent>;
    steps: Array<GoogleInteractionStep>;
    usage: GoogleInteractionUsage;
}

struct GoogleInteractionWithoutOutputs {
    id: string;
    object: string;
    model: string;
    agent: string;
    status: GoogleInteractionStatus;
    created: string;
    updated: string;
    role: string;
    previous_interaction_id: string;
    usage: GoogleInteractionUsage;
}

enum GoogleInteractionStatus {
    in_progress = 1;
    requires_action;
    completed;
    failed;
    cancelled;
    incomplete;
    requires_continuation;
}

struct GoogleInteractionStep {
    type: GoogleInteractionStepType;
    status: GoogleInteractionStatus;

    // Input / output / thought fields
    content: Array<GoogleInteractionContent>;
    text: string;
    signature: string;

    // Function call / result fields
    id: string;
    call_id: string;
    name: string;
    arguments: string;
    result: string;
    is_error: bool;

    error: GoogleInteractionError;
}

enum GoogleInteractionStepType {
    user_input = 1;
    system_input;
    model_output;
    thought;
    function_call;
    function_result;
}

struct GoogleInteractionContent {
    type: GoogleInteractionContentType;

    // Text fields
    text: string;

    // Thought fields
    summary: Array<GoogleInteractionTextContent>;
    signature: string;

    // Function call / result fields
    id: string;
    call_id: string;
    name: string;
    arguments: string;
    result: string;
    is_error: bool;
}

enum GoogleInteractionContentType {
    text = 1;
    thought;
    function_call;
    function_result;
}

struct GoogleInteractionTextContent {
    type: GoogleInteractionContentType;
    text: string;
}

struct GoogleInteractionUsage {
    total_input_tokens: u32;
    total_cached_tokens: u32;
    total_output_tokens: u32;
    total_tool_use_tokens: u32;
    total_thought_tokens: u32;
    total_tokens: u32;
}

struct GoogleInteractionError {
    code: string;
    message: string;
}

enum GoogleInteractionEvent {
    None;
    InteractionCreated;
    InteractionStart;
    InteractionStatusUpdate;
    InteractionComplete;
    InteractionCompleted;
    StepStart;
    StepDelta;
    StepStop;
    ContentStart;
    ContentDelta;
    ContentStop;
    Error;
}

struct GoogleInteractionEventData {
    event_type: string;
    event_id: string;
    interaction_id: string;
    status: GoogleInteractionStatus;
    index: u32;
    interaction: GoogleInteractionWithoutOutputs;
    step: GoogleInteractionStep;
    content: GoogleInteractionContent;
    delta: GoogleInteractionDelta;
    error: GoogleInteractionError;
}

struct GoogleInteractionDelta {
    type: GoogleInteractionDeltaType;
    text: string;
    content: GoogleInteractionTextContent;
    signature: string;
    id: string;
    call_id: string;
    name: string;
    arguments: string;
    partial_arguments: string;
    arguments_delta: string;
}

enum GoogleInteractionDeltaType {
    text = 1;
    thought_summary;
    thought_signature;
    function_call;
    arguments;
    arguments_delta;
}

#private

// Agent functions
agent_system_instructions := "Do not use latex in the output and make the output text easy to read without formatting. Call the set_title function after the first user message and whenever the topic of the conversation changes.\n"; #const

implement_mode_instructions := """
You are an expert coding agent that will be making changes to this codebase:
- Communicate clearly using accurate, technical language
- Write clean, reusable code that fits well in the codebase
- Follow best practices for the language
- Ensure the build succeeds before finishing
"""; #const

research_mode_instructions := """
You are an expert software engineer that will be planning changes and should not make code changes
- Communicate clearly using accurate, technical language
- Plan clean, reusable architecture that fits well in the codebase
- Follow best practices for the language
"""; #const

suggest_mode_instructions := """
You are an expert software engineer that will be making suggestions on what to change and fix in the codebase and should not make code changes
- Communicate clearly using accurate, technical language
- Critically analyze current architecture and suggest improvements
- Reuse existing patterns and designs when appropriate
- Follow best practices for the language
"""; #const

string get_agent_instructions(AgentMode mode) #inline {
    mode_instructions: string;

    switch mode {
        case AgentMode.Implement;
            mode_instructions = implement_mode_instructions;
        case AgentMode.Research;
            mode_instructions = research_mode_instructions;
        case AgentMode.Suggest;
            mode_instructions = suggest_mode_instructions;
    }

    return temp_string(agent_system_instructions, mode_instructions);
}

string build_initial_agent_context(Workspace* workspace) {
    found_agents_file, agents_instructions := read_workspace_agents_file(workspace);
    skills_prompt := build_available_skills_prompt(workspace);

    if !found_agents_file return skills_prompt;
    if string_is_empty(skills_prompt) return agents_instructions;

    defer free_allocation(agents_instructions.data);
    defer free_allocation(skills_prompt.data);

    total_length := agents_instructions.length + 2 + skills_prompt.length;
    combined_buffer := cast(u8*, allocate(total_length));
    memory_copy(combined_buffer, agents_instructions.data, agents_instructions.length);
    combined_buffer[agents_instructions.length] = '\n';
    combined_buffer[agents_instructions.length + 1] = '\n';
    memory_copy(combined_buffer + agents_instructions.length + 2, skills_prompt.data, skills_prompt.length);

    combined: string = { length = total_length; data = combined_buffer; }
    return combined;
}

agents_instructions_prefix := "Instructions from AGENTS.md:\n\n"; #const

bool, string read_workspace_agents_file(Workspace* workspace) {
    if string_is_empty(workspace.directory) return false, empty_string;

    file_path := temp_string(workspace.directory, "/AGENTS.md");
    found, file_contents := read_file(file_path, allocate);
    if !found return false, empty_string;
    defer if file_contents.data != null free_allocation(file_contents.data);

    has_content := false;
    each i in file_contents.length {
        if !is_whitespace(file_contents[i]) {
            has_content = true;
            break;
        }
    }

    if !has_content return false, empty_string;

    total_length := agents_instructions_prefix.length + file_contents.length;
    instructions_buffer := cast(u8*, allocate(total_length));
    memory_copy(instructions_buffer, agents_instructions_prefix.data, agents_instructions_prefix.length);
    memory_copy(instructions_buffer + agents_instructions_prefix.length, file_contents.data, file_contents.length);

    instructions: string = { length = total_length; data = instructions_buffer; }
    return true, instructions;
}

struct FunctionCall {
    name: string;
    call_id: string;
    arguments: string;
}

struct FunctionCallResult {
    name: string;
    call_id: string;
    output: string;
    allocated: bool;
}

struct AgentResponseState {
    response_id: string;
    function_calls: Array<FunctionCall>;

    // Streaming state
    openai_event: OpenAIResponseEvent;
    google_event: GoogleInteractionEvent;
    pending_call_name: string;
    pending_call_id: string;
    pending_call_arguments: Array<u8>;
    pending_call_arguments_length: u64;
    pending_call_completed: bool;

    // Message state
    pending_message_type: AgentMessageType;
    pending_message: Array<u8>;
    pending_message_length: u64;
}

reset_response_state(AgentResponseState* state) {
    if state.function_calls.length {
        each function_call in state.function_calls {
            if !string_is_empty(function_call.name) {
                free_allocation(function_call.name.data);
            }
            if !string_is_empty(function_call.arguments) {
                free_allocation(function_call.arguments.data);
            }
        }
        free_allocation(state.function_calls.data);
        state.function_calls.length = 0;
        state.function_calls.data = null;
    }

    if !string_is_empty(state.response_id) {
        free_allocation(state.response_id.data);
        state.response_id = empty_string;
    }

    if !string_is_empty(state.pending_call_name) {
        free_allocation(state.pending_call_name.data);
        state.pending_call_name = empty_string;
        state.pending_call_id = empty_string;
    }

    if state.pending_call_arguments.length {
        free_allocation(state.pending_call_arguments.data);
        state.pending_call_arguments.length = 0;
        state.pending_call_arguments.data = null;
    }
    state.pending_call_arguments_length = 0;
    state.pending_call_completed = false;

    if state.pending_message.length {
        free_allocation(state.pending_message.data);
        state.pending_message.length = 0;
        state.pending_message.data = null;
    }
    state.pending_message_length = 0;
    state.pending_message_type = cast(AgentMessageType, 0);

    state.openai_event = OpenAIResponseEvent.None;
    state.google_event = GoogleInteractionEvent.None;
}

add_agent_message(Workspace* workspace, AgentMessageType type, string text) {
    if string_is_empty(text) return;

    text_copy := text;
    allocate_strings(&text_copy);
    entry: AgentMessage = {
        type = type;
        text = text_copy;
    }
    array_insert(&workspace.agent_data.messages, entry, allocate, reallocate);
}

append_pending_message(Workspace* workspace, AgentResponseState* state, AgentMessageType type, string fragment) {
    if string_is_empty(fragment) return;

    if state.pending_message_length > 0 && state.pending_message_type != type {
        flush_pending_message(workspace, state);
    }

    state.pending_message_type = type;
    needed := state.pending_message_length + fragment.length;
    if state.pending_message.length < needed {
        new_size := (needed / 1024 + 1) * 1024;
        resize_buffer(&state.pending_message, new_size);
    }

    memory_copy(state.pending_message.data + state.pending_message_length, fragment.data, fragment.length);
    state.pending_message_length = needed;
}

flush_pending_message(Workspace* workspace, AgentResponseState* state) {
    if state.pending_message_length == 0 return;

    text: string = { length = state.pending_message_length; data = state.pending_message.data; }
    add_agent_message(workspace, state.pending_message_type, text);
    state.pending_message_length = 0;
    state.pending_message_type = cast(AgentMessageType, 0);
}

session_file_magic := "AGNT"; #const
session_file_version: u16 = 1; #const
session_file_header_size: u64 = 8; #const
session_record_header_size: u64 = 5; #const

enum SessionFieldTag : u8 {
    Title = 1;
    Url;
    AgentType;
    Model;
    LastResponseId;
    Context;
    MessageCount;
    Message;
}

write_u16_le(u8* destination, u16 value) #inline {
    destination[0] = cast(u8, value & 0xFF);
    destination[1] = cast(u8, (value >> 8) & 0xFF);
}

write_u32_le(u8* destination, u32 value) #inline {
    destination[0] = cast(u8, value & 0xFF);
    destination[1] = cast(u8, (value >> 8) & 0xFF);
    destination[2] = cast(u8, (value >> 16) & 0xFF);
    destination[3] = cast(u8, (value >> 24) & 0xFF);
}

u16 read_u16_le(u8* source) #inline {
    return cast(u16, source[0]) | (cast(u16, source[1]) << 8);
}

u32 read_u32_le(u8* source) #inline {
    return cast(u32, source[0]) |
           (cast(u32, source[1]) << 8) |
           (cast(u32, source[2]) << 16) |
           (cast(u32, source[3]) << 24);
}

write_session_field_header(u8* destination, u64* offset, SessionFieldTag tag, u32 length) #inline {
    destination[*offset] = cast(u8, tag);
    write_u32_le(destination + *offset + 1, length);
    *offset += session_record_header_size;
}

write_session_string_field(u8* destination, u64* offset, SessionFieldTag tag, string value) #inline {
    if string_is_empty(value) return;
    write_session_field_header(destination, offset, tag, cast(u32, value.length));
    memory_copy(destination + *offset, value.data, value.length);
    *offset += value.length;
}

write_session_u8_field(u8* destination, u64* offset, SessionFieldTag tag, u8 value) #inline {
    write_session_field_header(destination, offset, tag, 1);
    destination[*offset] = value;
    *offset += 1;
}

write_session_u32_field(u8* destination, u64* offset, SessionFieldTag tag, u32 value) #inline {
    write_session_field_header(destination, offset, tag, 4);
    write_u32_le(destination + *offset, value);
    *offset += 4;
}

bool validate_session_file_header(u8* data, u64 length) {
    if length < session_file_header_size return false;

    magic: string = { length = 4; data = data; }
    if magic != session_file_magic return false;

    version := read_u16_le(data + 4);
    if version != session_file_version return false;

    return true;
}

bool read_next_session_field(u8* data, u64 total_length, u64* offset, SessionFieldTag* tag, u8** payload, u32* payload_length) {
    if *offset + session_record_header_size > total_length return false;

    field_tag := cast(SessionFieldTag, data[*offset]);
    field_length := read_u32_le(data + *offset + 1);
    payload_start := *offset + session_record_header_size;
    if payload_start + field_length > total_length return false;

    *tag = field_tag;
    *payload = data + payload_start;
    *payload_length = field_length;
    *offset = payload_start + field_length;
    return true;
}

save_agent_state(Workspace* workspace) {
    model_index := workspace.agent_data.model;
    if model_index < 0 || model_index >= models.length return;

    model := models[model_index];
    model_settings := agent_settings[model.api];

    if string_is_empty(workspace.agent_data.session_id) {
        workspace.agent_data.session_id = generate_session_id();
    }

    total_size: u64 = session_file_header_size;
    if !string_is_empty(workspace.agent_data.title)                total_size += session_record_header_size + workspace.agent_data.title.length;
    if !string_is_empty(model_settings.url)                        total_size += session_record_header_size + model_settings.url.length;
    total_size += session_record_header_size + 1;
    if !string_is_empty(model.name)                                total_size += session_record_header_size + model.name.length;
    if !string_is_empty(workspace.agent_data.previous_response_id) total_size += session_record_header_size + workspace.agent_data.previous_response_id.length;
    total_size += session_record_header_size + 4;
    total_size += session_record_header_size + 4;
    each message in workspace.agent_data.messages {
        total_size += session_record_header_size + 1 + message.text.length;
    }

    output_buffer := cast(u8*, allocate(total_size));
    defer free_allocation(output_buffer);

    memory_copy(output_buffer, session_file_magic.data, 4);
    write_u16_le(output_buffer + 4, session_file_version);
    write_u16_le(output_buffer + 6, 0);
    offset: u64 = session_file_header_size;

    write_session_string_field(output_buffer, &offset, SessionFieldTag.Title, workspace.agent_data.title);
    write_session_string_field(output_buffer, &offset, SessionFieldTag.Url, model_settings.url);
    write_session_u8_field(output_buffer, &offset, SessionFieldTag.AgentType, cast(u8, model_settings.type));
    write_session_string_field(output_buffer, &offset, SessionFieldTag.Model, model.name);
    write_session_string_field(output_buffer, &offset, SessionFieldTag.LastResponseId, workspace.agent_data.previous_response_id);
    write_session_u32_field(output_buffer, &offset, SessionFieldTag.Context, workspace.agent_data.context);
    write_session_u32_field(output_buffer, &offset, SessionFieldTag.MessageCount, cast(u32, workspace.agent_data.messages.length));
    each message in workspace.agent_data.messages {
        write_session_field_header(output_buffer, &offset, SessionFieldTag.Message, cast(u32, 1 + message.text.length));
        output_buffer[offset++] = cast(u8, message.type);
        if message.text.length {
            memory_copy(output_buffer + offset, message.text.data, message.text.length);
            offset += message.text.length;
        }
    }

    directory_name := sanitize_directory_name(workspace.directory);
    state_file_path := temp_string(home_directory, "/Documents/", application_name, "/agent/", directory_name, "/", workspace.agent_data.session_id);

    create_directories_recursively(state_file_path);

    opened, state_file := open_file(state_file_path, FileFlags.Create | FileFlags.Truncate);
    if !opened {
        log("Unable to write agent state file: '%'\n", state_file_path);
        return;
    }

    write_buffer_to_file(state_file, output_buffer, offset);
    close_file(state_file);
}

string generate_session_id() {
    a := cast(u32, random_integer());
    b := cast(u32, random_integer());
    c := cast(u32, random_integer());
    d := cast(u32, random_integer());
    perf := get_performance_counter();
    a ^= cast(u32, perf & 0xFFFFFFFF);
    b ^= cast(u32, perf >> 32);

    return format_string("%-%-%-%-%", allocate,
        uint_format(a, 16, 8),
        uint_format((b >> 16) & 0xFFFF, 16, 4),
        uint_format((b & 0x0FFF) | 0x4000, 16, 4),
        uint_format(((c >> 16) & 0x3FFF) | 0x8000, 16, 4),
        uint_format((cast(u64, c & 0xFFFF) << 32) | cast(u64, d), 16, 12));
}

string sanitize_directory_name(string directory) #inline {
    trimmed := directory;
    while trimmed.length > 0 && (trimmed[trimmed.length - 1] == '/' || trimmed[trimmed.length - 1] == '\\') {
        trimmed.length--;
    }

    start: s64 = 0;
    while start < trimmed.length && (trimmed[start] == '/' || trimmed[start] == '\\') {
        start++;
    }

    if start >= trimmed.length {
        return "root";
    }

    length := trimmed.length - start;
    buffer: Array<u8>[length];
    out_length: s64 = 0;

    each i in start..trimmed.length - 1 {
        c := trimmed[i];
        if c == ':' {
            continue;
        }
        if c == '/' || c == '\\' {
            buffer[out_length++] = '_';
        }
        else {
            buffer[out_length++] = c;
        }
    }

    result: string = { length = out_length; data = buffer.data; }
    return result;
}

string handle_function_calls(Workspace* workspace, AgentModel model, string domain, string response_id, Array<FunctionCall> function_calls) {
    results: Array<FunctionCallResult>[function_calls.length];

    each function_call, i in function_calls {
        output, allocated := call_function(workspace, function_call);
        results[i] = {
            name = function_call.name;
            call_id = function_call.call_id;
            output = output;
            allocated = allocated;
        }
    }

    request_text := build_function_call_results_request(workspace, model, domain, response_id, results);

    each result in results {
        if result.allocated {
            free_allocation(result.output.data);
        }
    }

    return request_text;
}

Array<ToolSchema> get_tool_schemas(AgentMode mode) #inline {
    if mode == AgentMode.Implement return tool_schemas;
    return read_only_tool_schemas;
}

string, bool call_function(Workspace* workspace, FunctionCall function_call) {
    each tool in tools {
        if tool.name == function_call.name {
            if workspace.agent_data.mode != AgentMode.Implement && !tool.read_only {
                return "{\"success\":false,\"error\":\"Tool is not allowed in current agent mode\"}", false;
            }
            return tool.call(workspace, function_call.arguments);
        }
    }

    return "{\"success\":false,\"error\":\"Unknown tool\"}", false;
}

// API Dispatch
string build_models_request(Workspace* workspace, AgentSettings setting, string domain) {
    switch setting.type {
        case AgentType.OpenAI;
            return build_openai_models_request(workspace, setting, domain);
        case AgentType.Google;
            return build_google_models_request(workspace, setting, domain);
    }

    return empty_string;
}

parse_models_response(AgentType type, u32 api_index, string body) {
    switch type {
        case AgentType.OpenAI;
            parse_openai_models_response(api_index, body);
        case AgentType.Google;
            parse_google_models_response(api_index, body);
    }
}

string build_agent_request(Workspace* workspace, AgentModel model, string domain, string response_id, string message, string follow_up_message = empty_string) {
    model_settings := agent_settings[model.api];
    switch model_settings.type {
        case AgentType.OpenAI;
            return build_openai_request(workspace, model, domain, response_id, message, follow_up_message);
        case AgentType.Google;
            return build_google_request(workspace, model, domain, response_id, message, follow_up_message);
    }

    return empty_string;
}

string build_function_call_results_request(Workspace* workspace, AgentModel model, string domain, string response_id, Array<FunctionCallResult> results) {
    model_settings := agent_settings[model.api];
    switch model_settings.type {
        case AgentType.OpenAI;
            return build_openai_function_call_results_request(workspace, model, domain, response_id, results);
        case AgentType.Google;
            return build_google_function_call_results_request(workspace, model, domain, response_id, results);
    }

    return empty_string;
}

parse_agent_response(Workspace* workspace, AgentType type, string body, AgentResponseState* state) {
    switch type {
        case AgentType.OpenAI;
            parse_openai_response(workspace, body, state);
        case AgentType.Google;
            parse_google_response(workspace, body, state);
    }
}

parse_agent_stream_chunk(Workspace* workspace, AgentType type, string chunk, AgentResponseState* state) {
    switch type {
        case AgentType.OpenAI;
            parse_openai_stream_chunk(workspace, chunk, state);
        case AgentType.Google;
            parse_google_stream_chunk(workspace, chunk, state);
    }
}

// OpenAI API
string build_openai_models_request(Workspace* workspace, AgentSettings setting, string domain) {
    request: HTTPRequest = {
        version = HTTPVersion.HTTP1_1;
        method = HTTPMethod.GET;
        connection = HTTPConnection.Close;
        resource = "/v1/models";
        host = domain;
    }

    if !string_is_empty(setting.token) {
        request.authorization = temp_string("Bearer ", setting.token);
    }

    return serialize_http_request(request, allocate_from_request_buffer, workspace);
}

parse_openai_models_response(u32 api_index, string body) {
    model_list := parse_json<OpenAIModelResponse>(body);
    agent_model: AgentModel = { api = api_index; }

    each model in model_list.data {
        if string_is_empty(model.shutdown_date) {
            allocate_strings(&model.id);
            agent_model.name = model.id;
            array_insert(&models, agent_model, allocate, reallocate);
        }
    }

    if model_list.data.length {
        free_allocation(model_list.data.data);
    }
}

string build_openai_function_call_results_request(Workspace* workspace, AgentModel model, string domain, string response_id, Array<FunctionCallResult> results) {
    function_call_outputs: Array<OpenAIResponseOutput>[results.length];
    clear_memory(function_call_outputs.data, results.length * size_of(OpenAIResponseOutput));

    each result, i in results {
        function_call_outputs[i] = {
            type = OpenAIResponseOutputType.function_call_output;
            call_id = result.call_id;
            output = result.output;
        }
    }

    return build_openai_request(workspace, model, domain, response_id, empty_string, empty_string, function_call_outputs);
}

string build_openai_request(Workspace* workspace, AgentModel model, string domain, string response_id, string message = empty_string, string follow_up_message = empty_string, Params<OpenAIResponseOutput> function_call_output) {
    initial_messages: Array<OpenAIResponseOutput>[2];
    initial_message_content: Array<OpenAIResponseOutputContent>[1];
    follow_up_message_content: Array<OpenAIResponseOutputContent>[1];

    responses_request: OpenAIResponseRequest = {
        model = model.name;
        instructions = get_agent_instructions(workspace.agent_data.mode);
        stream = true;
        tools = get_tool_schemas(workspace.agent_data.mode);
    }

    if !string_is_empty(follow_up_message) && function_call_output.length == 0 {
        clear_memory(initial_messages.data, initial_messages.length * size_of(OpenAIResponseOutput));

        initial_message_content[0] = {
            type = OpenAIResponseOutputContentType.input_text;
            text = message;
        }
        follow_up_message_content[0] = {
            type = OpenAIResponseOutputContentType.input_text;
            text = follow_up_message;
        }

        initial_messages[0] = {
            type = OpenAIResponseOutputType.message;
            role = "user";
            content = initial_message_content;
        }
        initial_messages[1] = {
            type = OpenAIResponseOutputType.message;
            role = "user";
            content = follow_up_message_content;
        }

        responses_request.input_array = initial_messages;
    }
    else {
        responses_request.input = message;
        responses_request.input_array = function_call_output;
    }

    if !string_is_empty(response_id) {
        responses_request.previous_response_id = response_id;
    }

    body := serialize_json(responses_request, &workspace.agent_data.request_body_buffer);

    model_settings := agent_settings[model.api];

    request: HTTPRequest = {
        version = HTTPVersion.HTTP1_1;
        method = HTTPMethod.POST;
        connection = HTTPConnection.KeepAlive;
        resource = "/v1/responses";
        host = domain;
        content_type = "application/json";
        body = body;
    }

    if !string_is_empty(model_settings.token) {
        request.authorization = temp_string("Bearer ", model_settings.token);
    }

    return serialize_http_request(request, allocate_from_request_buffer, workspace);
}

parse_openai_response(Workspace* workspace, string body, AgentResponseState* state) {
    response_object := parse_json<OpenAIResponse>(body);
    allocate_strings(&response_object.id);
    state.response_id = response_object.id;

    each output in response_object.output {
        switch output.type {
            case OpenAIResponseOutputType.message;
            case OpenAIResponseOutputType.reasoning; {
                each content in output.content {
                    switch content.type {
                        case OpenAIResponseOutputContentType.output_text; {
                            if !string_is_empty(content.text) {
                                prepare_agent_buffer_for_message(workspace, AgentMessageType.Response);
                                add_to_agent_buffer(workspace, content.text);
                                ensure_agent_buffer_separator(workspace);
                                add_agent_message(workspace, AgentMessageType.Response, content.text);
                            }
                        }
                        case OpenAIResponseOutputContentType.reasoning_text; {
                            if !string_is_empty(content.text) {
                                prepare_agent_buffer_for_message(workspace, AgentMessageType.Thinking);
                                add_to_agent_buffer(workspace, content.text, BufferLineFlags.Thinking);
                                ensure_agent_buffer_separator(workspace);
                                add_agent_message(workspace, AgentMessageType.Thinking, content.text);
                            }
                        }
                    }
                }
            }
            case OpenAIResponseOutputType.function_call; {
                allocate_strings(&output.name, &output.call_id);
                allocate_strings(&output.arguments);
                function_call: FunctionCall = {
                    name = output.name;
                    call_id = output.call_id;
                    arguments = output.arguments;
                }
                array_insert(&state.function_calls, function_call, allocate, reallocate);
            }
        }

        if output.content.length
            free_allocation(output.content.data);
    }

    if response_object.output.length
        free_allocation(response_object.output.data);

    workspace.agent_data.context = response_object.usage.total_tokens;
}

parse_openai_stream_chunk(Workspace* workspace, string chunk, AgentResponseState* state) {
    if starts_with(chunk, "event: ") {
        state.openai_event = parse_openai_event_name(chunk);
    }
    else if starts_with(chunk, "data: ") {
        event_data := parse_json<OpenAIResponseEventData>(chunk, 6);
        switch state.openai_event {
            case OpenAIResponseEvent.OutputItemAdded; {
                if event_data.item.type == OpenAIResponseOutputType.function_call {
                    if !string_is_empty(state.pending_call_name) {
                        free_allocation(state.pending_call_name.data);
                    }
                    allocate_strings(&event_data.item.name, &event_data.item.call_id);
                    state.pending_call_name = event_data.item.name;
                    state.pending_call_id = event_data.item.call_id;
                }
            }
            case OpenAIResponseEvent.ReasoningTextDelta; {
                if !string_is_empty(event_data.delta) {
                    workspace.agent_data.status = AgentStatus.Thinking;
                    prepare_agent_buffer_for_message(workspace, AgentMessageType.Thinking);
                    add_to_agent_buffer(workspace, event_data.delta, BufferLineFlags.Thinking);
                    append_pending_message(workspace, state, AgentMessageType.Thinking, event_data.delta);
                }
            }
            case OpenAIResponseEvent.OutputTextDelta; {
                if !string_is_empty(event_data.delta) {
                    workspace.agent_data.status = AgentStatus.Outputting;
                    prepare_agent_buffer_for_message(workspace, AgentMessageType.Response);
                    add_to_agent_buffer(workspace, event_data.delta);
                    append_pending_message(workspace, state, AgentMessageType.Response, event_data.delta);
                }
            }
            case OpenAIResponseEvent.ReasoningTextDone; {
                flush_pending_message(workspace, state);
                workspace.agent_data.status = AgentStatus.ThinkingComplete;
                ensure_agent_buffer_separator(workspace);
                trigger_window_update();
            }
            case OpenAIResponseEvent.OutputTextDone; {
                flush_pending_message(workspace, state);
            }
            case OpenAIResponseEvent.FunctionCallArgumentsDone; {
                allocate_strings(&event_data.arguments);
                function_call: FunctionCall = {
                    name = state.pending_call_name;
                    call_id = state.pending_call_id;
                    arguments = event_data.arguments;
                }
                state.pending_call_name = empty_string;
                state.pending_call_id = empty_string;
                array_insert(&state.function_calls, function_call, allocate, reallocate);
            }
            case OpenAIResponseEvent.Completed; {
                flush_pending_message(workspace, state);
                allocate_strings(&event_data.response.id);
                state.response_id = event_data.response.id;
                workspace.agent_data.context = event_data.response.usage.total_tokens;
            }
        }
    }
}

bool send_agent_request(Workspace* workspace, bool use_ssl, string domain, string port, string request_text, bool close = false) {
    workspace.agent_data.status = AgentStatus.Ready;

    reconnected := false;
    if close || (use_ssl && workspace.agent_data.ssl == null) || !socket_is_connected(workspace.agent_data.socket) {
        reconnected = true;
        success, socket := connect_to_socket_with_retry(domain, port);
        if !success {
            close_and_clear_socket(workspace, use_ssl);
            workspace.agent_data.status = AgentStatus.UnableToConnect;
            return false;
        }

        close_socket(workspace.agent_data.socket);
        workspace.agent_data.socket = socket;

        if use_ssl {
            if workspace.agent_data.ssl != null {
                SSL_free(workspace.agent_data.ssl);
                workspace.agent_data.ssl = null;
            }

            ssl_success, ssl := connect_ssl(socket, domain);
            if !ssl_success {
                close_and_clear_socket(workspace, use_ssl);
                workspace.agent_data.status = AgentStatus.UnableToConnect;
                return false;
            }

            workspace.agent_data.ssl = ssl;
        }
    }

    sent: bool;
    sent_length: u64;
    if use_ssl {
        sent, sent_length = socket_send_ssl(workspace.agent_data.ssl, request_text.data, request_text.length);
    }
    else {
        sent_length_s32: s32;
        sent, sent_length_s32 = socket_send(workspace.agent_data.socket, request_text.data, request_text.length);
        sent_length = sent_length_s32;
    }

    if !sent {
        if !reconnected {
            return send_agent_request(workspace, use_ssl, domain, port, request_text, true);
        }

        close_and_clear_socket(workspace, use_ssl);
        workspace.agent_data.status = AgentStatus.Disconnected;
    }

    return sent;
}

OpenAIResponseEvent parse_openai_event_name(string chunk) {
    start := 7;
    while start < chunk.length && is_whitespace(chunk[start]) {
        start++;
    }

    event_name: string = { data = chunk.data + start; }
    while start < chunk.length && !is_whitespace(chunk[start++]) {
        event_name.length++;
    }

    name_parts := split_string(event_name, '.');
    if name_parts.length < 2 return OpenAIResponseEvent.None;

    event := OpenAIResponseEvent.None;
    if name_parts[1] == "created" {
        event = OpenAIResponseEvent.Created;
    }
    else if name_parts[1] == "in_progress" {
        event = OpenAIResponseEvent.InProgress;
    }
    else if name_parts[1] == "output_item" {
        assert(name_parts.length >= 3);
        if name_parts[2] == "added" {
            event = OpenAIResponseEvent.OutputItemAdded;
        }
        else if name_parts[2] == "done" {
            event = OpenAIResponseEvent.OutputItemDone;
        }
    }
    else if name_parts[1] == "content_part" {
        assert(name_parts.length >= 3);
        if name_parts[2] == "added" {
            event = OpenAIResponseEvent.ContentPartAdded;
        }
        else if name_parts[2] == "done" {
            event = OpenAIResponseEvent.ContentPartDone;
        }
    }
    else if name_parts[1] == "reasoning_text" {
        assert(name_parts.length >= 3);
        if name_parts[2] == "delta" {
            event = OpenAIResponseEvent.ReasoningTextDelta;
        }
        else if name_parts[2] == "done" {
            event = OpenAIResponseEvent.ReasoningTextDone;
        }
    }
    else if name_parts[1] == "output_text" {
        assert(name_parts.length >= 3);
        if name_parts[2] == "delta" {
            event = OpenAIResponseEvent.OutputTextDelta;
        }
        else if name_parts[2] == "done" {
            event = OpenAIResponseEvent.OutputTextDone;
        }
    }
    else if name_parts[1] == "function_call_arguments" {
        assert(name_parts.length >= 3);
        if name_parts[2] == "done" {
            event = OpenAIResponseEvent.FunctionCallArgumentsDone;
        }
    }
    else if name_parts[1] == "completed" {
        event = OpenAIResponseEvent.Completed;
    }

    return event;
}


// Google API
string build_google_models_request(Workspace* workspace, AgentSettings setting, string domain) {
    headers: Array<HTTPHeader>[1];
    request: HTTPRequest = {
        version = HTTPVersion.HTTP1_1;
        method = HTTPMethod.GET;
        connection = HTTPConnection.Close;
        resource = "/v1beta/models?pageSize=1000";
        host = domain;
    }

    if !string_is_empty(setting.token) {
        headers[0] = { name = "x-goog-api-key"; value = setting.token; }
        request.headers = headers;
    }

    return serialize_http_request(request, allocate_from_request_buffer, workspace);
}

parse_google_models_response(u32 api_index, string body) {
    model_list := parse_json<GoogleModelResponse>(body);
    agent_model: AgentModel = { api = api_index; }

    each model in model_list.models {
        supports_generation := false;
        each method in model.supportedGenerationMethods {
            if method == "generateContent" {
                supports_generation = true;
                break;
            }
        }

        if model.supportedGenerationMethods.length {
            free_allocation(model.supportedGenerationMethods.data);
        }

        if supports_generation {
            model_name := model.name;
            if starts_with(model_name, "models/") {
                model_name.length -= 7;
                model_name.data += 7;
            }

            if !string_is_empty(model_name) {
                allocate_strings(&model_name);
                agent_model.name = model_name;
                array_insert(&models, agent_model, allocate, reallocate);
            }
        }
    }

    if model_list.models.length {
        free_allocation(model_list.models.data);
    }
}

string build_google_function_call_results_request(Workspace* workspace, AgentModel model, string domain, string response_id, Array<FunctionCallResult> results) {
    function_call_results: Array<GoogleInteractionContent>[results.length];
    clear_memory(function_call_results.data, results.length * size_of(GoogleInteractionContent));

    each result, i in results {
        function_call_results[i] = {
            type = GoogleInteractionContentType.function_result;
            name = result.name;
            call_id = result.call_id;
            result = result.output;
        }
    }

    return build_google_request(workspace, model, domain, response_id, empty_string, empty_string, function_call_results);
}

string build_google_request(Workspace* workspace, AgentModel model, string domain, string response_id, string message = empty_string, string follow_up_message = empty_string, Params<GoogleInteractionContent> function_call_results) {
    initial_text_contents: Array<GoogleInteractionTextContent>[2];

    interaction_request: GoogleInteractionRequest = {
        model = model.name;
        system_instruction = get_agent_instructions(workspace.agent_data.mode);
        generation_config = {
            thinking_summaries = GoogleInteractionThinkingSummaries.auto;
        }
        tools = get_tool_schemas(workspace.agent_data.mode);
        stream = true;
        store = true;
    }

    if !string_is_empty(follow_up_message) && function_call_results.length == 0 {
        initial_text_contents[0] = {
            type = GoogleInteractionContentType.text;
            text = message;
        }
        initial_text_contents[1] = {
            type = GoogleInteractionContentType.text;
            text = follow_up_message;
        }
        interaction_request.input_text_contents = initial_text_contents;
    }
    else {
        interaction_request.input = message;
        interaction_request.input_contents = function_call_results;
    }

    if !string_is_empty(response_id) {
        interaction_request.previous_interaction_id = response_id;
    }

    body := serialize_json(interaction_request, &workspace.agent_data.request_body_buffer);

    model_settings := agent_settings[model.api];

    headers: Array<HTTPHeader>[1];
    request: HTTPRequest = {
        version = HTTPVersion.HTTP1_1;
        method = HTTPMethod.POST;
        connection = HTTPConnection.KeepAlive;
        resource = "/v1beta/interactions";
        host = domain;
        content_type = "application/json";
        body = body;
    }

    if !string_is_empty(model_settings.token) {
        headers[0] = { name = "x-goog-api-key"; value = model_settings.token; }
        request.headers = headers;
    }

    return serialize_http_request(request, allocate_from_request_buffer, workspace);
}

parse_google_response(Workspace* workspace, string body, AgentResponseState* state) {
    response_object := parse_json<GoogleInteraction>(body);
    if !string_is_empty(response_object.id) {
        if !string_is_empty(state.response_id) {
            free_allocation(state.response_id.data);
        }
        allocate_strings(&response_object.id);
        state.response_id = response_object.id;
    }

    each step in response_object.steps {
        switch step.type {
            case GoogleInteractionStepType.model_output; {
                if !string_is_empty(step.text) {
                    prepare_agent_buffer_for_message(workspace, AgentMessageType.Response);
                    add_to_agent_buffer(workspace, step.text);
                    ensure_agent_buffer_separator(workspace);
                    add_agent_message(workspace, AgentMessageType.Response, step.text);
                }
                each content in step.content {
                    if content.type == GoogleInteractionContentType.text && !string_is_empty(content.text) {
                        prepare_agent_buffer_for_message(workspace, AgentMessageType.Response);
                        add_to_agent_buffer(workspace, content.text);
                        ensure_agent_buffer_separator(workspace);
                        add_agent_message(workspace, AgentMessageType.Response, content.text);
                    }
                    if content.summary.length {
                        free_allocation(content.summary.data);
                    }
                }
            }
            case GoogleInteractionStepType.thought; {
                if !string_is_empty(step.text) {
                    prepare_agent_buffer_for_message(workspace, AgentMessageType.Thinking);
                    add_to_agent_buffer(workspace, step.text, BufferLineFlags.Thinking);
                    ensure_agent_buffer_separator(workspace);
                    add_agent_message(workspace, AgentMessageType.Thinking, step.text);
                }
                each content in step.content {
                    if !string_is_empty(content.text) {
                        prepare_agent_buffer_for_message(workspace, AgentMessageType.Thinking);
                        add_to_agent_buffer(workspace, content.text, BufferLineFlags.Thinking);
                        ensure_agent_buffer_separator(workspace);
                        add_agent_message(workspace, AgentMessageType.Thinking, content.text);
                    }
                    each summary in content.summary {
                        if !string_is_empty(summary.text) {
                            prepare_agent_buffer_for_message(workspace, AgentMessageType.Thinking);
                            add_to_agent_buffer(workspace, summary.text, BufferLineFlags.Thinking);
                            ensure_agent_buffer_separator(workspace);
                            add_agent_message(workspace, AgentMessageType.Thinking, summary.text);
                        }
                    }
                    if content.summary.length {
                        free_allocation(content.summary.data);
                    }
                }
            }
            case GoogleInteractionStepType.function_call; {
                call_id := step.call_id;
                if string_is_empty(call_id) call_id = step.id;
                arguments := step.arguments;
                if string_is_empty(arguments) arguments = "{}";

                allocate_strings(&step.name, &call_id);
                allocate_strings(&arguments);
                function_call: FunctionCall = {
                    name = step.name;
                    call_id = call_id;
                    arguments = arguments;
                }
                array_insert(&state.function_calls, function_call, allocate, reallocate);
            }
        }

        if step.content.length {
            free_allocation(step.content.data);
        }
    }

    if response_object.steps.length {
        free_allocation(response_object.steps.data);
    }

    each output in response_object.outputs {
        switch output.type {
            case GoogleInteractionContentType.text; {
                if !string_is_empty(output.text) {
                    prepare_agent_buffer_for_message(workspace, AgentMessageType.Response);
                    add_to_agent_buffer(workspace, output.text);
                    ensure_agent_buffer_separator(workspace);
                    add_agent_message(workspace, AgentMessageType.Response, output.text);
                }
            }
            case GoogleInteractionContentType.thought; {
                if !string_is_empty(output.text) {
                    prepare_agent_buffer_for_message(workspace, AgentMessageType.Thinking);
                    add_to_agent_buffer(workspace, output.text, BufferLineFlags.Thinking);
                    ensure_agent_buffer_separator(workspace);
                    add_agent_message(workspace, AgentMessageType.Thinking, output.text);
                }
                each summary in output.summary {
                    if !string_is_empty(summary.text) {
                        prepare_agent_buffer_for_message(workspace, AgentMessageType.Thinking);
                        add_to_agent_buffer(workspace, summary.text, BufferLineFlags.Thinking);
                        ensure_agent_buffer_separator(workspace);
                        add_agent_message(workspace, AgentMessageType.Thinking, summary.text);
                    }
                }
            }
            case GoogleInteractionContentType.function_call; {
                call_id := output.call_id;
                if string_is_empty(call_id) call_id = output.id;
                arguments := output.arguments;
                if string_is_empty(arguments) arguments = "{}";

                allocate_strings(&output.name, &call_id);
                allocate_strings(&arguments);
                function_call: FunctionCall = {
                    name = output.name;
                    call_id = call_id;
                    arguments = arguments;
                }
                array_insert(&state.function_calls, function_call, allocate, reallocate);
            }
        }

        if output.summary.length {
            free_allocation(output.summary.data);
        }
    }

    if response_object.outputs.length {
        free_allocation(response_object.outputs.data);
    }

    workspace.agent_data.context = response_object.usage.total_tokens;
}

parse_google_stream_chunk(Workspace* workspace, string chunk, AgentResponseState* state) {
    pos: u64 = 0;
    while pos < chunk.length {
        line_start := pos;
        while pos < chunk.length && chunk[pos] != '\n' {
            pos++;
        }

        line_end := pos;
        if line_end > line_start && chunk[line_end - 1] == '\r' {
            line_end--;
        }
        if pos < chunk.length && chunk[pos] == '\n' {
            pos++;
        }

        line: string = { length = line_end - line_start; data = chunk.data + line_start; }
        if line.length == 0 continue;

        if starts_with(line, "event: ") {
            event_name: string = { length = line.length - 7; data = line.data + 7; }
            state.google_event = parse_google_event_name(event_name);
        }
        else if starts_with(line, "data: ") {
            payload: string = { length = line.length - 6; data = line.data + 6; }
            if payload == "[DONE]" continue;

            event_data := parse_json<GoogleInteractionEventData>(line, 6);
            event := state.google_event;
            if !string_is_empty(event_data.event_type) {
                event = parse_google_event_name(event_data.event_type);
            }

            switch event {
                case GoogleInteractionEvent.InteractionCreated;
                case GoogleInteractionEvent.InteractionStart; {
                    if !string_is_empty(event_data.interaction.id) {
                        if !string_is_empty(state.response_id) {
                            free_allocation(state.response_id.data);
                        }
                        allocate_strings(&event_data.interaction.id);
                        state.response_id = event_data.interaction.id;
                    }
                }
                case GoogleInteractionEvent.StepStart; {
                    if event_data.step.type == GoogleInteractionStepType.function_call {
                        if !string_is_empty(state.pending_call_name) {
                            free_allocation(state.pending_call_name.data);
                        }
                        call_id := event_data.step.call_id;
                        if string_is_empty(call_id) call_id = event_data.step.id;
                        allocate_strings(&event_data.step.name, &call_id);
                        state.pending_call_name = event_data.step.name;
                        state.pending_call_id = call_id;
                        state.pending_call_arguments_length = 0;
                        state.pending_call_completed = false;
                    }
                }
                case GoogleInteractionEvent.ContentStart; {
                    if event_data.content.type == GoogleInteractionContentType.function_call {
                        if !string_is_empty(state.pending_call_name) {
                            free_allocation(state.pending_call_name.data);
                        }
                        call_id := event_data.content.call_id;
                        if string_is_empty(call_id) call_id = event_data.content.id;
                        allocate_strings(&event_data.content.name, &call_id);
                        state.pending_call_name = event_data.content.name;
                        state.pending_call_id = call_id;
                        state.pending_call_arguments_length = 0;
                        state.pending_call_completed = false;
                    }
                }
                case GoogleInteractionEvent.StepDelta;
                case GoogleInteractionEvent.ContentDelta; {
                    switch event_data.delta.type {
                        case GoogleInteractionDeltaType.thought_summary; {
                            thought_text := event_data.delta.content.text;
                            if string_is_empty(thought_text) thought_text = event_data.delta.text;
                            if !string_is_empty(thought_text) {
                                workspace.agent_data.status = AgentStatus.Thinking;
                                prepare_agent_buffer_for_message(workspace, AgentMessageType.Thinking);
                                add_to_agent_buffer(workspace, thought_text, BufferLineFlags.Thinking);
                                append_pending_message(workspace, state, AgentMessageType.Thinking, thought_text);
                            }
                        }
                        case GoogleInteractionDeltaType.text; {
                            if !string_is_empty(event_data.delta.text) {
                                workspace.agent_data.status = AgentStatus.Outputting;
                                prepare_agent_buffer_for_message(workspace, AgentMessageType.Response);
                                add_to_agent_buffer(workspace, event_data.delta.text);
                                append_pending_message(workspace, state, AgentMessageType.Response, event_data.delta.text);
                            }
                        }
                        case GoogleInteractionDeltaType.function_call; {
                            if !string_is_empty(event_data.delta.arguments) {
                                name := event_data.delta.name;
                                call_id := event_data.delta.call_id;
                                if string_is_empty(call_id) call_id = event_data.delta.id;

                                if !string_is_empty(name) {
                                    allocate_strings(&name, &call_id);
                                    if !string_is_empty(state.pending_call_name) {
                                        free_allocation(state.pending_call_name.data);
                                        state.pending_call_name = empty_string;
                                        state.pending_call_id = empty_string;
                                    }
                                }
                                else {
                                    name = state.pending_call_name;
                                    call_id = state.pending_call_id;
                                    state.pending_call_name = empty_string;
                                    state.pending_call_id = empty_string;
                                }

                                arguments := event_data.delta.arguments;
                                allocate_strings(&arguments);
                                function_call: FunctionCall = {
                                    name = name;
                                    call_id = call_id;
                                    arguments = arguments;
                                }
                                array_insert(&state.function_calls, function_call, allocate, reallocate);
                                state.pending_call_arguments_length = 0;
                                state.pending_call_completed = true;
                            }
                            else {
                                if !string_is_empty(event_data.delta.name) {
                                    if !string_is_empty(state.pending_call_name) {
                                        free_allocation(state.pending_call_name.data);
                                    }
                                    call_id := event_data.delta.call_id;
                                    if string_is_empty(call_id) call_id = event_data.delta.id;
                                    allocate_strings(&event_data.delta.name, &call_id);
                                    state.pending_call_name = event_data.delta.name;
                                    state.pending_call_id = call_id;
                                }

                                if !string_is_empty(event_data.delta.partial_arguments) {
                                    append_pending_arguments(state, event_data.delta.partial_arguments);
                                }
                                else if !string_is_empty(event_data.delta.arguments_delta) {
                                    append_pending_arguments(state, event_data.delta.arguments_delta);
                                }
                            }
                        }
                        case GoogleInteractionDeltaType.arguments;
                        case GoogleInteractionDeltaType.arguments_delta; {
                            if !string_is_empty(event_data.delta.partial_arguments) {
                                append_pending_arguments(state, event_data.delta.partial_arguments);
                            }
                            else if !string_is_empty(event_data.delta.arguments_delta) {
                                append_pending_arguments(state, event_data.delta.arguments_delta);
                            }
                            else if !string_is_empty(event_data.delta.arguments) {
                                append_pending_arguments(state, event_data.delta.arguments);
                            }
                        }
                    }
                }
                case GoogleInteractionEvent.StepStop;
                case GoogleInteractionEvent.ContentStop; {
                    flush_pending_message(workspace, state);
                    if workspace.agent_data.status == AgentStatus.Thinking {
                        workspace.agent_data.status = AgentStatus.ThinkingComplete;
                        ensure_agent_buffer_separator(workspace);
                        trigger_window_update();
                    }

                    is_function_call := event_data.step.type == GoogleInteractionStepType.function_call ||
                        event_data.content.type == GoogleInteractionContentType.function_call ||
                        !string_is_empty(state.pending_call_name);

                    if state.pending_call_completed {
                        state.pending_call_completed = false;
                    }
                    else if is_function_call {
                        name := state.pending_call_name;
                        call_id := state.pending_call_id;
                        state.pending_call_name = empty_string;
                        state.pending_call_id = empty_string;

                        if string_is_empty(name) {
                            if event_data.step.type == GoogleInteractionStepType.function_call {
                                name = event_data.step.name;
                                call_id = event_data.step.call_id;
                                if string_is_empty(call_id) call_id = event_data.step.id;
                            }
                            else {
                                name = event_data.content.name;
                                call_id = event_data.content.call_id;
                                if string_is_empty(call_id) call_id = event_data.content.id;
                            }
                            allocate_strings(&name, &call_id);
                        }

                        if !string_is_empty(name) {
                            arguments: string;
                            if !string_is_empty(event_data.step.arguments) {
                                arguments = event_data.step.arguments;
                            }
                            else if !string_is_empty(event_data.content.arguments) {
                                arguments = event_data.content.arguments;
                            }
                            else if state.pending_call_arguments_length {
                                arguments = { length = state.pending_call_arguments_length; data = state.pending_call_arguments.data; }
                            }
                            else {
                                arguments = "{}";
                            }

                            allocate_strings(&arguments);
                            state.pending_call_arguments_length = 0;

                            function_call: FunctionCall = {
                                name = name;
                                call_id = call_id;
                                arguments = arguments;
                            }
                            array_insert(&state.function_calls, function_call, allocate, reallocate);
                        }
                        else {
                            state.pending_call_arguments_length = 0;
                        }
                    }
                }
                case GoogleInteractionEvent.InteractionComplete;
                case GoogleInteractionEvent.InteractionCompleted; {
                    flush_pending_message(workspace, state);
                    if !string_is_empty(event_data.interaction.id) {
                        if !string_is_empty(state.response_id) {
                            free_allocation(state.response_id.data);
                        }
                        allocate_strings(&event_data.interaction.id);
                        state.response_id = event_data.interaction.id;
                    }
                    workspace.agent_data.context = event_data.interaction.usage.total_tokens;
                }
                case GoogleInteractionEvent.Error; {
                    if !string_is_empty(event_data.error.message) {
                        log("Google interaction error (%): %\n", event_data.error.code, event_data.error.message);
                    }
                }
            }

            if event_data.step.content.length {
                free_allocation(event_data.step.content.data);
            }
            if event_data.content.summary.length {
                free_allocation(event_data.content.summary.data);
            }
        }
    }
}

append_pending_arguments(AgentResponseState* state, string fragment) {
    needed := state.pending_call_arguments_length + fragment.length;
    if state.pending_call_arguments.length < needed {
        new_size := (needed / 256 + 1) * 256;
        resize_buffer(&state.pending_call_arguments, new_size);
    }

    memory_copy(state.pending_call_arguments.data + state.pending_call_arguments_length, fragment.data, fragment.length);
    state.pending_call_arguments_length = needed;
}

GoogleInteractionEvent parse_google_event_name(string raw_name) {
    start := 0;
    while start < raw_name.length && is_whitespace(raw_name[start]) {
        start++;
    }

    event_name: string = { data = raw_name.data + start; }
    while start < raw_name.length && !is_whitespace(raw_name[start++]) {
        event_name.length++;
    }

    if event_name == "interaction.created"        return GoogleInteractionEvent.InteractionCreated;
    if event_name == "interaction.start"          return GoogleInteractionEvent.InteractionStart;
    if event_name == "interaction.status_update"  return GoogleInteractionEvent.InteractionStatusUpdate;
    if event_name == "interaction.complete"       return GoogleInteractionEvent.InteractionComplete;
    if event_name == "interaction.completed"      return GoogleInteractionEvent.InteractionCompleted;
    if event_name == "step.start"                 return GoogleInteractionEvent.StepStart;
    if event_name == "step.delta"                 return GoogleInteractionEvent.StepDelta;
    if event_name == "step.stop"                  return GoogleInteractionEvent.StepStop;
    if event_name == "content.start"              return GoogleInteractionEvent.ContentStart;
    if event_name == "content.delta"              return GoogleInteractionEvent.ContentDelta;
    if event_name == "content.stop"               return GoogleInteractionEvent.ContentStop;
    if event_name == "error"                      return GoogleInteractionEvent.Error;

    return GoogleInteractionEvent.None;
}

// Models
load_models_job(int thread, JobData data) {
    models_loaded = false;

    if models.length {
        each model in models {
            free_allocation(model.name.data);
        }

        free_allocation(models.data);
        models.length = 0;
    }

    workspace := get_workspace();
    semaphore_wait(&workspace.agent_data.request_mutex);
    defer semaphore_release(&workspace.agent_data.request_mutex);

    each setting, i in agent_settings {
        use_ssl, domain, port := parse_url(setting.url);

        request_text := build_models_request(workspace, setting, domain);
        if string_is_empty(request_text) continue;

        success, socket := connect_to_socket_with_retry(domain, port);
        ssl: SSL*;

        if !success continue;

        if use_ssl {
            success, ssl = connect_ssl(socket, domain);
            if !success {
                close_socket(socket);
                continue;
            }
        }

        sent: u64;
        if use_ssl {
            success, sent = socket_send_ssl(ssl, request_text.data, request_text.length);
        }
        else {
            sent_s32: s32;
            success, sent_s32 = socket_send(socket, request_text.data, request_text.length);
            sent = sent_s32;
        }

        if !success {
            close_socket(socket);
            if use_ssl SSL_free(ssl);
            continue;
        }

        carry := 0;
        desired_buffer_size := 0;
        response_parsed := false;
        receiving_chunks := false;
        chunked_body: Array<u8>;
        chunked_body_length: u64 = 0;

        while true {
            if carry == workspace.agent_data.response_buffer.length {
                resize_buffer(&workspace.agent_data.response_buffer, carry + 1000);
            }
            else if desired_buffer_size > workspace.agent_data.response_buffer.length {
                resize_buffer(&workspace.agent_data.response_buffer, desired_buffer_size);
                desired_buffer_size = 0;
            }

            received: bool;
            length: u64;
            if use_ssl {
                received, length = socket_receive_ssl(ssl, workspace.agent_data.response_buffer.data + carry, workspace.agent_data.response_buffer.length - carry);
            }
            else {
                length_s32: s32;
                received, length_s32 = socket_receive(socket, workspace.agent_data.response_buffer.data + carry, workspace.agent_data.response_buffer.length - carry);
                if !received || length_s32 <= 0 break;
                length = length_s32;
            }
            if !received || length == 0 break;

            response_text: string = { length = length + carry; data = workspace.agent_data.response_buffer.data; }

            if !response_parsed {
                valid, index, response := parse_http_response(response_text);
                if valid {
                    response_parsed = true;
                    carry = 0;
                    if response.transfer_encoding == "chunked" {
                        receiving_chunks = true;
                        response_text = { length = response_text.length - index; data = response_text.data + index; }
                    }
                    else {
                        parse_models_response(setting.type, i, response.body);
                        break;
                    }
                }
                else {
                    carry = response_text.length;
                }
            }

            if receiving_chunks {
                has_end_chunk := false;
                pos: u64 = 0;
                while pos < response_text.length {
                    valid, index, chunk_size := http_get_chunk_size(response_text, pos);
                    if !valid || chunk_size >= response_text.length || index + chunk_size >= response_text.length {
                        carry = response_text.length - pos;
                        memory_copy(workspace.agent_data.response_buffer.data, response_text.data + pos, carry);

                        needed := index - pos + chunk_size;
                        if workspace.agent_data.response_buffer.length < needed {
                            desired_buffer_size = (needed / 1000 + 1) * 1000;
                        }
                        break;
                    }

                    carry = 0;
                    pos = index;

                    if chunk_size {
                        needed_body := chunked_body_length + chunk_size;
                        if chunked_body.length < needed_body {
                            new_size := (needed_body / 4096 + 1) * 4096;
                            resize_buffer(&chunked_body, new_size);
                        }

                        memory_copy(chunked_body.data + chunked_body_length, response_text.data + pos, chunk_size);
                        chunked_body_length = needed_body;
                        pos += chunk_size + 2;
                    }
                    else {
                        has_end_chunk = true;
                        break;
                    }
                }

                if has_end_chunk {
                    body: string = { length = chunked_body_length; data = chunked_body.data; }
                    parse_models_response(setting.type, i, body);
                    break;
                }
            }
        }

        if chunked_body.length {
            free_allocation(chunked_body.data);
        }

        close_socket(socket);
        if use_ssl {
            SSL_free(ssl);
        }
    }

    models_loaded = true;
}


bool is_model_allowed_for_workspace(Workspace* workspace, AgentModel model) {
    if workspace.agent_data.status == AgentStatus.UrlNotConfigured return false;
    if workspace.agent_data.provider_index < 0 return true;
    return model.api == workspace.agent_data.provider_index;
}

Array<ListEntry> get_models() {
    return model_entries;
}

int get_model_count() {
    workspace := get_workspace();
    if workspace.agent_data.status == AgentStatus.UrlNotConfigured return 0;
    if workspace.agent_data.provider_index < 0 {
        return models.length;
    }

    count := 0;
    each model in models {
        if is_model_allowed_for_workspace(workspace, model) {
            count++;
        }
    }

    return count;
}

change_model_filter(string filter) {
    workspace := get_workspace();

    if models.length > model_entries_reserved {
        while model_entries_reserved < models.length {
            model_entries_reserved += model_entries_block_size;
        }

        reallocate_array(&model_entries, model_entries_reserved);
    }

    model_entries.length = 0;
    has_filter := !string_is_empty(filter);
    each model, i in models {
        if !is_model_allowed_for_workspace(workspace, model) continue;

        if !has_filter || string_contains(model.name, filter, false) {
            model_entries[model_entries.length++] = {
                key = i;
                name = model.name;
            }
        }
    }
}

select_model(int key) {
    workspace := get_workspace();
    if is_agent_request_in_progress(workspace) return;
    if key < 0 || key >= models.length return;

    new_model := models[key];
    if !is_model_allowed_for_workspace(workspace, new_model) return;

    if workspace.agent_data.model >= 0 && workspace.agent_data.model < models.length {
        current_model := models[workspace.agent_data.model];
        if current_model.api != new_model.api {
            close_and_clear_socket(workspace, workspace.agent_data.ssl != null);
        }
    }

    workspace.agent_data.model = key;
}

model_entries: Array<ListEntry>;
model_entries_reserved := 0;
model_entries_block_size := 10; #const


// Sessions
struct AgentSessionEntry {
    session_id: string;
    file_path: string;
    title: string;
    last_modified: u64;
}

sessions_mutex: Semaphore;
session_list_entries: Array<AgentSessionEntry>;
session_entries: Array<ListEntry>;
session_entries_reserved := 0;
session_entries_block_size := 10; #const

clear_session_list_entries() {
    if session_list_entries.length {
        each session in session_list_entries {
            if !string_is_empty(session.session_id) {
                free_allocation(session.session_id.data);
            }
            if !string_is_empty(session.file_path) {
                free_allocation(session.file_path.data);
            }
            if !string_is_empty(session.title) {
                free_allocation(session.title.data);
            }
        }

        free_allocation(session_list_entries.data);
        session_list_entries.length = 0;
        session_list_entries.data = null;
    }
}

load_sessions_list() {
    workspace := get_workspace();
    directory_name := sanitize_directory_name(workspace.directory);
    sessions_directory := temp_string(home_directory, "/Documents/", application_name, "/agent/", directory_name);

    semaphore_wait(&sessions_mutex);
    defer semaphore_release(&sessions_mutex);

    clear_session_list_entries();

    iterator: DirectoryIterator;
    if !start_directory_search(&iterator, sessions_directory) return;
    defer finish_directory_search(&iterator);

    file_name: string;
    is_directory: bool;
    header_buffer: CArray<u8>[1024];

    while get_next_directory_entry(&iterator, &file_name, &is_directory) {
        if is_directory || file_name == "." || file_name == ".." continue;

        file_path := temp_string(sessions_directory, "/", file_name);
        opened, session_file := open_file(file_path);
        if !opened continue;

        read_success, bytes_read := read_file_into_buffer(session_file, &header_buffer, header_buffer.length);
        close_file(session_file);

        if !read_success || bytes_read <= 0 continue;
        if !validate_session_file_header(&header_buffer, cast(u64, bytes_read)) continue;

        title := empty_string;
        offset: u64 = session_file_header_size;
        tag: SessionFieldTag;
        payload: u8*;
        payload_length: u32;

        while read_next_session_field(&header_buffer, cast(u64, bytes_read), &offset, &tag, &payload, &payload_length) {
            if tag == SessionFieldTag.Title {
                title = { length = payload_length; data = payload; }
                break;
            }
            else if tag == SessionFieldTag.Message {
                break;
            }
        }

        if string_is_empty(title) {
            title = file_name;
        }

        allocated_file_path := file_path;
        allocate_strings(true, &allocated_file_path);

        entry: AgentSessionEntry = {
            session_id = copy_string(file_name);
            file_path = allocated_file_path;
            title = copy_string(title);
            last_modified = file_get_last_modified(allocated_file_path);
        }

        array_insert(&session_list_entries, entry, allocate, reallocate);
    }

    if session_list_entries.length > 1 {
        each i in 1..session_list_entries.length - 1 {
            current := session_list_entries[i];
            j := i;
            while j > 0 && session_list_entries[j - 1].last_modified < current.last_modified {
                session_list_entries[j] = session_list_entries[j - 1];
                j--;
            }
            session_list_entries[j] = current;
        }
    }

    if !string_is_empty(workspace.agent_data.session_id) {
        each session, i in session_list_entries {
            if session.session_id == workspace.agent_data.session_id {
                if i > 0 {
                    current_session := session;
                    j := i;
                    while j > 0 {
                        session_list_entries[j] = session_list_entries[j - 1];
                        j--;
                    }
                    session_list_entries[0] = current_session;
                }
                break;
            }
        }
    }
}

Array<ListEntry> get_sessions() {
    return session_entries;
}

int get_session_count() {
    return session_list_entries.length;
}

change_session_filter(string filter) {
    if session_list_entries.length > session_entries_reserved {
        while session_entries_reserved < session_list_entries.length {
            session_entries_reserved += session_entries_block_size;
        }

        reallocate_array(&session_entries, session_entries_reserved);
    }

    if string_is_empty(filter) {
        session_entries.length = session_list_entries.length;
        each session, i in session_list_entries {
            session_entries[i] = {
                key = i;
                name = session.title;
            }
        }
    }
    else {
        session_entries.length = 0;
        each session, i in session_list_entries {
            if string_contains(session.title, filter, false) {
                session_entries[session_entries.length++] = {
                    key = i;
                    name = session.title;
                }
            }
        }
    }
}

append_agent_buffer_new_line(Buffer* buffer) {
    end_line := get_buffer_line(buffer, buffer.line_count - 1);
    if end_line.length > 0 {
        add_new_line(null, buffer, end_line, false, false);
    }
}

append_agent_buffer_separator(Buffer* buffer) {
    end_line := get_buffer_line(buffer, buffer.line_count - 1);
    if end_line.length > 0 {
        end_line = add_new_line(null, buffer, end_line, false, false);
        add_new_line(null, buffer, end_line, false, false);
    }
    else if end_line.previous != null && end_line.previous.length > 0 {
        end_line.flags = BufferLineFlags.None;
        add_new_line(null, buffer, end_line, false, false);
    }
}

append_agent_buffer_message(Buffer* buffer, AgentMessageType message_type, string text, AgentMessageType* previous_message_type) {
    if *previous_message_type != cast(AgentMessageType, 0) {
        if *previous_message_type == AgentMessageType.Tool && message_type == AgentMessageType.Tool {
            append_agent_buffer_new_line(buffer);
        }
        else {
            append_agent_buffer_separator(buffer);
        }
    }

    flags := BufferLineFlags.None;
    switch message_type {
        case AgentMessageType.User;     flags = BufferLineFlags.Message;
        case AgentMessageType.Thinking; flags = BufferLineFlags.Thinking;
        case AgentMessageType.Response; flags = BufferLineFlags.None;
        case AgentMessageType.Tool;     flags = BufferLineFlags.None;
    }

    add_text_to_end_of_buffer(buffer, text, false, flags);
    *previous_message_type = message_type;
}

load_session_preview(int thread, JobData data) {
    request := cast(SelectedEntryRequest*, data.pointer);
    defer free_allocation(request);

    file_path := empty_string;
    semaphore_wait(&sessions_mutex);
    if request.key >= 0 && request.key < session_list_entries.length {
        file_path = session_list_entries[request.key].file_path;
        allocate_strings(true, &file_path);
    }
    semaphore_release(&sessions_mutex);

    if string_is_empty(file_path) return;
    defer free_allocation(file_path.data);

    found, file_contents := read_file(file_path, allocate);
    if !found return;
    defer free_allocation(file_contents.data);

    if !validate_session_file_header(file_contents.data, file_contents.length) return;

    preview_buffer := new<Buffer>();
    preview_buffer.read_only = true;
    preview_buffer.line_count = 1;
    preview_buffer.line_count_digits = 1;
    preview_buffer.lines = allocate_line();
    preview_buffer.last_line = preview_buffer.lines;

    previous_message_type := cast(AgentMessageType, 0);
    offset: u64 = session_file_header_size;
    tag: SessionFieldTag;
    payload: u8*;
    payload_length: u32;

    while read_next_session_field(file_contents.data, file_contents.length, &offset, &tag, &payload, &payload_length) {
        if tag == SessionFieldTag.Message && payload_length >= 1 {
            message_type := cast(AgentMessageType, payload[0]);
            message_text: string = { length = payload_length - 1; data = payload + 1; }
            append_agent_buffer_message(preview_buffer, message_type, message_text, &previous_message_type);
        }
    }

    calculate_line_digits(preview_buffer);
    set_pending_selected_entry(request.request_id, preview_buffer, true);
}

select_session(int key) {
    workspace := get_workspace();
    if is_agent_request_in_progress(workspace) return;

    session_id := empty_string;
    file_path := empty_string;
    semaphore_wait(&sessions_mutex);
    if key >= 0 && key < session_list_entries.length {
        session_id = copy_string(session_list_entries[key].session_id);
        file_path = session_list_entries[key].file_path;
        allocate_strings(true, &file_path);
    }
    semaphore_release(&sessions_mutex);

    if string_is_empty(file_path) {
        if !string_is_empty(session_id) free_allocation(session_id.data);
        return;
    }
    defer free_allocation(file_path.data);

    found, file_contents := read_file(file_path, allocate);
    if !found {
        free_allocation(session_id.data);
        return;
    }
    defer free_allocation(file_contents.data);

    if !validate_session_file_header(file_contents.data, file_contents.length) {
        free_allocation(session_id.data);
        return;
    }

    reset_agent_data(workspace);
    workspace.agent_data.session_id = session_id;

    saved_url := empty_string;
    saved_type: AgentType;
    saved_model := empty_string;
    messages_capacity: u64 = 0;
    previous_message_type := cast(AgentMessageType, 0);

    offset: u64 = session_file_header_size;
    tag: SessionFieldTag;
    payload: u8*;
    payload_length: u32;

    while read_next_session_field(file_contents.data, file_contents.length, &offset, &tag, &payload, &payload_length) {
        switch tag {
            case SessionFieldTag.Title; {
                if !string_is_empty(workspace.agent_data.title) {
                    free_allocation(workspace.agent_data.title.data);
                }
                title: string = { length = payload_length; data = payload; }
                workspace.agent_data.title = copy_string(title);
            }
            case SessionFieldTag.Url; {
                saved_url = { length = payload_length; data = payload; }
            }
            case SessionFieldTag.AgentType; {
                if payload_length == 1 {
                    saved_type = cast(AgentType, payload[0]);
                }
            }
            case SessionFieldTag.Model; {
                saved_model = { length = payload_length; data = payload; }
            }
            case SessionFieldTag.LastResponseId; {
                if !string_is_empty(workspace.agent_data.previous_response_id) {
                    free_allocation(workspace.agent_data.previous_response_id.data);
                }
                response_id: string = { length = payload_length; data = payload; }
                workspace.agent_data.previous_response_id = copy_string(response_id);
            }
            case SessionFieldTag.Context; {
                if payload_length == 4 {
                    workspace.agent_data.context = read_u32_le(payload);
                }
            }
            case SessionFieldTag.MessageCount; {
                if payload_length == 4 && workspace.agent_data.messages.data == null {
                    message_count := read_u32_le(payload);
                    if message_count > 0 {
                        blocks := (cast(u64, message_count) + ARRAY_BLOCK_SIZE - 1) / ARRAY_BLOCK_SIZE;
                        messages_capacity = blocks * ARRAY_BLOCK_SIZE;
                        workspace.agent_data.messages.data = cast(AgentMessage*, allocate(messages_capacity * size_of(AgentMessage)));
                    }
                }
            }
            case SessionFieldTag.Message; {
                if payload_length >= 1 {
                    message_type := cast(AgentMessageType, payload[0]);
                    message_text: string = { length = payload_length - 1; data = payload + 1; }
                    if !string_is_empty(message_text) {
                        text_copy := copy_string(message_text);
                        entry: AgentMessage = {
                            type = message_type;
                            text = text_copy;
                        }
                        if workspace.agent_data.messages.length < messages_capacity {
                            workspace.agent_data.messages.data[workspace.agent_data.messages.length++] = entry;
                        }
                        else {
                            array_insert(&workspace.agent_data.messages, entry, allocate, reallocate);
                        }
                        append_agent_buffer_message(&workspace.agent_data.buffer, message_type, message_text, &previous_message_type);
                    }
                }
            }
        }
    }

    if previous_message_type != cast(AgentMessageType, 0) {
        append_agent_buffer_separator(&workspace.agent_data.buffer);
        workspace.agent_data.last_buffer_message_type = previous_message_type;
    }
    calculate_line_digits(&workspace.agent_data.buffer);

    provider_index := -1;
    if !string_is_empty(saved_url) {
        each setting, i in agent_settings {
            if setting.url == saved_url {
                provider_index = i;
                if setting.type == saved_type break;
            }
        }
    }

    if provider_index < 0 {
        workspace.agent_data = {
            model = -1;
            provider_index = -1;
            status = AgentStatus.UrlNotConfigured;
            buffer = { read_only = true; }
        }
    }
    else {
        if workspace.agent_data.messages.length > 0 || !string_is_empty(workspace.agent_data.previous_response_id) {
            workspace.agent_data.provider_index = provider_index;
        }

        matched_model := -1;
        if models_loaded && !string_is_empty(saved_model) {
            each model, i in models {
                if model.api == provider_index && model.name == saved_model {
                    matched_model = i;
                    break;
                }
            }
        }

        if matched_model >= 0 {
            workspace.agent_data.model = matched_model;
        }
        else if workspace.agent_data.provider_index >= 0 &&
                workspace.agent_data.model >= 0 && workspace.agent_data.model < models.length &&
                !is_model_allowed_for_workspace(workspace, models[workspace.agent_data.model]) {
            workspace.agent_data.model = -1;
        }
    }

    workspace.agent_data = {
        buffer = { write_start_line = workspace.agent_data.buffer.line_count - 1; }
        buffer_window = {
            line = workspace.agent_data.buffer.line_count - 1;
            cursor = 0;
        }
    }
    adjust_start_line(&workspace.agent_data.buffer_window, workspace, !workspace.agent_data.display_thinking);

    if workspace.left_window.buffer_window != &workspace.agent_data.buffer_window &&
       workspace.right_window.buffer_window != &workspace.agent_data.buffer_window {
        open_agent_window_command();
    }
}

cleanup_sessions() {
    semaphore_wait(&sessions_mutex);
    session_entries.length = 0;
    clear_session_list_entries();
    semaphore_release(&sessions_mutex);
}


// HTTP helpers
bool, string, string parse_url(string url) {
    ssl: bool;
    domain, port: string;
    if starts_with(url, "https://") {
        url.length -= 8;
        url.data += 8;
        ssl = true;
    }
    else if starts_with(url, "http://") {
        url.length -= 7;
        url.data += 7;
    }

    parts := split_string(url, ':');
    if parts.length == 1 {
        domain = parts[0];
        if ssl port = "443";
        else   port = "80";
    }
    else if parts.length >= 2 {
        domain = parts[0];
        port = parts[1];
    }

    return ssl, domain, port;
}

bool, u64, u64 http_get_chunk_size(string text, u64 i) {
    size: u64;

    while i < text.length {
        char := text[i];
        if char == '\r' {
            if (i < text.length - 1) && text[i + 1] == '\n' {
                return true, i + 2, size;
            }
            break;
        }

        if size > 0x0FFFFFFFFFFFFFFF {
            break;
        }
        size *= 16;
        if char >= '0' && char <= '9' {
            size += char - '0';
        }
        else if char >= 'a' && char <= 'f' {
            size += char - 'a' + 10;

        }
        else if char >= 'A' && char <= 'F' {
            size += char - 'A' + 10;
        }
        else {
            break;
        }

        i++;
    }

    return false, i, 0;
}

void* allocate_from_request_buffer(u64 length, void* data) {
    workspace := cast(Workspace*, data);

    if workspace.agent_data.request_buffer.length < length {
        increment_size := 1000; #const
        new_size := workspace.agent_data.request_buffer.length + increment_size;
        while new_size < length {
            new_size += increment_size;
        }

        resize_buffer(&workspace.agent_data.request_buffer, new_size);
    }

    return workspace.agent_data.request_buffer.data;
}


// Sockets
bool socket_is_connected(Socket socket) {
    connected: bool;

    #if os == OS.Linux {
        connected = socket.socket > 0;
    }
    #if os == OS.Windows {
        connected = socket.socket != null;
    }

    if connected {
        byte: u8;
        success, bytes := socket_send(socket, &byte, 0);
        connected = success;
    }

    return connected;
}

bool, Socket connect_to_socket_with_retry(string domain, string port) {
    socket: Socket;
    success, address_info := lookup_address(domain, port);
    if !success return false, socket;

    each i in 5 {
        success, socket = connect_socket(address_info);
        if success break;
        sleep(500);
    }

    return success, socket;
}

close_and_clear_socket(Workspace* workspace, bool use_ssl) {
    #if os == OS.Linux {
        if workspace.agent_data.socket.socket > 0 {
            close_socket(workspace.agent_data.socket);
            workspace.agent_data.socket.socket = 0;
        }
    }
    #if os == OS.Windows {
        if workspace.agent_data.socket.socket != null {
            close_socket(workspace.agent_data.socket);
            workspace.agent_data.socket.socket = null;
        }
    }

    if use_ssl && workspace.agent_data.ssl != null {
        SSL_free(workspace.agent_data.ssl);
        workspace.agent_data.ssl = null;
    }
}

struct AddressInfoRecord {
    domain: string;
    port: string;
    address_info: AddressInfo;
    next: AddressInfoRecord*;
}

address_infos_head: AddressInfoRecord*;

bool, AddressInfo lookup_address(string domain, string port) {
    record := address_infos_head;
    while record {
        if record.domain == domain && record.port == port {
            return true, record.address_info;
        }
        record = record.next;
    }

    success, address_info := lookup_ip_address_tcp(domain, port);
    if success {
        new_record := new<AddressInfoRecord>();
        new_record.domain = domain;
        new_record.port = port;
        new_record.address_info = address_info;

        while true {
            head := address_infos_head;
            new_record.next = head;
            if compare_exchange(&address_infos_head, new_record, head) == head {
                break;
            }
        }
    }

    return success, address_info;
}


// Agent buffer functions
string get_agent_title() {
    workspace := get_workspace();

    model: string;
    if workspace.agent_data.model < 0 || workspace.agent_data.model >= models.length {
        model = "No model selected";
    }
    else {
        model = models[workspace.agent_data.model].name;
    }

    title := workspace.agent_data.title;
    if string_is_empty(title) {
        title = "New Session";
    }

    status: string;
    switch workspace.agent_data.status {
        case AgentStatus.Ready;            status = "Ready";
        case AgentStatus.UnableToConnect;  status = "Unable to connect";
        case AgentStatus.Disconnected;     status = "Disconnected";
        case AgentStatus.Pending;          status = "Pending...";
        case AgentStatus.Thinking;         status = "Thinking...";
        case AgentStatus.ThinkingComplete; status = "Pending...";
        case AgentStatus.Outputting;       status = "Outputting...";
        case AgentStatus.FunctionCall;     status = "Calling functions";
        case AgentStatus.Cancelled;        status = "Cancelled";
        case AgentStatus.Done;             status = "Finished";
        case AgentStatus.UrlNotConfigured; status = "Model URL not configured";
    }

    return format_string("% | % | % | Context: % | %", temp_allocate, model, title, workspace.agent_data.mode, workspace.agent_data.context, status);
}

adjust_agent_window(Workspace* workspace, BufferLine* line, u32 original_line, u32 original_line_count) {
    both_windows_open := workspace.left_window.displayed && workspace.right_window.displayed;
    max_chars: u32;
    if both_windows_open {
        max_chars = global_font_config.max_chars_per_line - workspace.agent_data.buffer.line_count_digits - 1;
    }
    else {
        max_chars = global_font_config.max_chars_per_line_full - workspace.agent_data.buffer.line_count_digits - 1;
    }

    if original_line == original_line_count - 1 {
        if original_line_count != workspace.agent_data.buffer.line_count {
            workspace.agent_data.buffer_window.line = workspace.agent_data.buffer.line_count - 1;
            adjust_start_line(&workspace.agent_data.buffer_window, workspace, !workspace.agent_data.display_thinking);
        }
        else if line.length > max_chars {
            adjust_start_line(&workspace.agent_data.buffer_window, workspace, !workspace.agent_data.display_thinking);
        }
    }

    trigger_window_update();
}


// SSL
ssl_initializing := false;
ssl_initialized := false;
ssl_context: SSL_CTX*;

bool, SSL* connect_ssl(Socket socket, string domain) {
    init_ssl();

    hostname := domain;
    allocate_strings(true, &hostname);
    defer free_allocation(hostname.data);

    return connect_socket_openssl(socket, hostname, ssl_context);
}

init_ssl() {
    if !ssl_initialized {
        if !ssl_initializing && !compare_exchange(&ssl_initializing, true, false) {
            CRYPTO_set_mem_functions(CRYPTO_malloc_impl, CRYPTO_realloc_impl, CRYPTO_free_impl);

            cacert: string;
            #if os == OS.Linux {
                if file_exists("/etc/ssl/certs/ca-certificates.crt") {
                    cacert = "/etc/ssl/certs/ca-certificates.crt";
                }
                else if file_exists("/etc/pki/tls/certs/ca-bundle.crt") {
                    cacert = "/etc/pki/tls/certs/ca-bundle.crt";
                }
                else if file_exists("/etc/ssl/cert.pem") {
                    cacert = "/etc/ssl/cert.pem";
                }
                else {
                    cacert = temp_string(get_program_directory(), "/cacert.pem");
                }
            }
            #if os == OS.Windows {
                cacert = temp_string(get_program_directory(), "/cacert.pem");
            }

            ssl_context = initialize_openssl(OpenSSLMethod.Client, cacert);
            assert(ssl_context != null, "Unable to initialize OpenSSL context");

            ssl_initialized = true;
        }
        else {
            while !ssl_initialized {
                sleep(1);
            }
        }
    }
}

void* CRYPTO_malloc_impl(u64 num, u8* file, int line) {
    str := convert_c_string(file);
    return allocate(num);
}

void* CRYPTO_realloc_impl(void* addr, u64 num, u8* file, int line) {
    str := convert_c_string(file);
    if addr == null return allocate(num);

    return reallocate(addr, 0, num);
}

CRYPTO_free_impl(void* addr, u8* file, int line) {
    str := convert_c_string(file);
    free_allocation(addr);
}
