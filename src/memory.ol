// Memory allocation (lock-free, ABA-safe)
init_memory() {
    init_fixed_arena(&tiny_arena, tiny_block_size, tiny_block_count);
    init_fixed_arena(&small_arena, small_block_size, small_block_count);
    init_general_allocator();
    init_line_allocator();
}

// General allocation
T* new<T>() #inline {
    value: T;
    size := size_of(T);
    pointer: T* = allocate(size);
    *pointer = value;

    return pointer;
}

/*

Lock-free memory allocator design

- Tiny arena (<= 64 bytes):
  32,768 fixed 64-byte slots (2 MB) with a lock-free Treiber stack (32-bit ABA tag + 32-bit index)
  and a lock-free CAS bump cursor.

- Small arena (65 .. 256 bytes):
  16,384 fixed 256-byte slots (4 MB) with the same lock-free Treiber stack + CAS bump cursor.

- General heap (257 bytes .. 256 KB):
  10 power-of-2 segregated size classes (512 B .. 256 KB), each with its own lock-free Treiber
  stack (32-bit ABA tag + 32-bit arena/offset block ID), backed by lock-free CAS bump
  allocation across 50 MB arenas. Allocations > 256 KB go directly to allocate_memory / free_memory.

- Line arena (BufferLine*):
  Lock-free Treiber stack (32-bit ABA tag + 24-bit arena/slot ID) backed by lock-free CAS bump
  allocation across lazily allocated 65,536-line arenas.

*/

void* allocate(u64 size) {
    // Pad out the size to make sure it is a multiple of 8
    padding := size % 8;
    if padding size += 8 - padding;

    if size <= tiny_block_size {
        success, pointer := try_fixed_allocation(&tiny_arena);
        if success return pointer;
    }

    if size <= small_block_size {
        success, pointer := try_fixed_allocation(&small_arena);
        if success return pointer;
    }

    if size > MAX_POOLED_BLOCK_SIZE {
        total_size := size_of(MemoryBlock) + size;
        block: MemoryBlock* = allocate_memory(total_size);
        block.size = size;
        block.id = BLOCK_EMPTY_ID;
        block.next_id = BLOCK_EMPTY_ID;
        block.bin = DIRECT_OS_BIN;
        return block + 1;
    }

    bin := get_size_bin(size);
    block := pop_free_block(bin);
    if block {
        result: void* = block + 1;
        clear_memory(result, size);
        return result;
    }

    block_size := get_bin_block_size(bin);
    block = allocate_from_general_arena(block_size, bin);
    return block + 1;
}

void* reallocate(void* pointer, u64 old_size, u64 size) {
    assert(pointer != null);
    if old_size >= size return pointer;

    // Pad out the size to make sure it is a multiple of 8
    padding := size % 8;
    if padding size += 8 - padding;

    // Handle tiny allocations
    if is_in_fixed_arena(&tiny_arena, pointer) {
        if size <= tiny_block_size {
            return pointer;
        }

        new_pointer := allocate(size);
        memory_copy(new_pointer, pointer, tiny_block_size);
        free_fixed_allocation(&tiny_arena, pointer);

        return new_pointer;
    }

    // Handle small allocations
    if is_in_fixed_arena(&small_arena, pointer) {
        if size <= small_block_size {
            return pointer;
        }

        new_pointer := allocate(size);
        memory_copy(new_pointer, pointer, small_block_size);
        free_fixed_allocation(&small_arena, pointer);

        return new_pointer;
    }

    // Convert pointer to memory block
    block := cast(MemoryBlock*, pointer) - 1;
    if size <= block.size return pointer;

    // Create a new allocation and free the existing memory block
    new_pointer := allocate(size);
    memory_copy(new_pointer, pointer, block.size);
    free_memory_block(block);

    return new_pointer;
}

free_allocation(void* pointer) {
    if pointer == null return;

    if is_in_fixed_arena(&tiny_arena, pointer) {
        free_fixed_allocation(&tiny_arena, pointer);
        return;
    }

    if is_in_fixed_arena(&small_arena, pointer) {
        free_fixed_allocation(&small_arena, pointer);
        return;
    }

    block := cast(MemoryBlock*, pointer) - 1;
    free_memory_block(block);
}

reallocate_array<T>(Array<T>* array, int length) {
    free_allocation(array.data);
    array.data = allocate(size_of(T) * length);
    array.length = length;
}

deallocate_arenas() {
    // print_arenas();

    each i in MAX_GENERAL_ARENAS {
        arena := &general_arenas[i];
        if arena.initialized && arena.data != null {
            free_memory(arena.data, arena.size);
            arena.data = null;
            arena.initialized = false;
        }
    }
}

print_arenas() {
    total_allocated, total_used, count: u64;

    each i in MAX_GENERAL_ARENAS {
        arena := &general_arenas[i];
        if !arena.initialized continue;

        count++;
        total_allocated += arena.size;
        total_used += arena.cursor;
        log("Arena %, Size = %, Used = %\n", i, arena.size, arena.cursor);
    }

    log("% arenas allocated, % mb allocated, % mb used\n", count, total_allocated / 1000000.0, total_used / 1000000.0);
}

// Line allocation (lock-free ABA-safe Treiber stack + CAS bump)
BufferLine* allocate_line(BufferLine* parent = null, BufferLine* previous = null) {
    line_memory_size := size_of(BufferLine) + line_buffer_length; #const
    lines_to_allocate := 0x10000; #const

    // Fast path: pop from lock-free free list
    while true {
        head := line_free_head;
        id := cast(u32, head & 0xFFFFFFFF);
        if id == LINE_EMPTY_ID break;

        tag := head >> 32;
        arena_index := id >> 16;
        slot_index := id & 0xFFFF;
        line: BufferLine* = line_arenas[arena_index].data + (cast(u64, slot_index) * line_memory_size);
        next_id_pointer := cast(u32*, &line.next);
        next_id := *next_id_pointer;

        new_head := ((tag + 1) << 32) | cast(u64, next_id);
        if compare_exchange(&line_free_head, new_head, head) == head {
            line.allocated = true;
            line.flags = BufferLineFlags.None;
            line.length = 0;
            line.parent = parent;
            line.previous = previous;
            line.next = null;
            line.child = null;
            return line;
        }
    }

    // Slow path: bump-allocate from line arenas
    i: u32 = active_line_arena_index;
    while i < line_arenas.length {
        line_arena := &line_arenas[i];

        if !line_arena.initialized {
            if !line_arena.initializing && compare_exchange(&line_arena.initializing, true, false) == false {
                line_arena.index = cast(u8, i);
                line_arena.bump_index = 0;
                line_arena.data = allocate_memory(line_memory_size * lines_to_allocate);
                line_arena.initialized = true;
            }
            else {
                while !line_arena.initialized {}
            }
        }

        while true {
            slot := line_arena.bump_index;
            if slot >= lines_to_allocate break;

            if compare_exchange(&line_arena.bump_index, slot + 1, slot) == slot {
                line: BufferLine* = line_arena.data + (cast(u64, slot) * line_memory_size);
                line.arena_index = cast(u8, i);
                line.index = cast(u16, slot);
                line.data.length = line_buffer_length;
                line.data.data = cast(void*, line) + size_of(BufferLine);
                line.allocated = true;
                line.flags = BufferLineFlags.None;
                line.length = 0;
                line.parent = parent;
                line.previous = previous;
                line.next = null;
                line.child = null;
                return line;
            }
        }

        if active_line_arena_index == i {
            compare_exchange(&active_line_arena_index, i + 1, i);
        }
        i++;
    }

    assert(false, "Unable to allocate new line arena");
    return null;
}

free_lines(BufferLine* line) {
    while line {
        next := line.next;
        free_line_and_children(line);
        line = next;
    }
}

free_line(BufferLine* line) {
    if line == null return;

    line.allocated = false;
    id := (cast(u32, line.arena_index) << 16) | cast(u32, line.index);
    next_id_pointer := cast(u32*, &line.next);

    while true {
        head := line_free_head;
        old_id := cast(u32, head & 0xFFFFFFFF);
        tag := head >> 32;

        *next_id_pointer = old_id;
        new_head := ((tag + 1) << 32) | cast(u64, id);
        if compare_exchange(&line_free_head, new_head, head) == head {
            return;
        }
    }
}

free_child_lines(BufferLine* line) {
    while line {
        next := line.next;
        free_line(line);
        line = next;
    }
}

free_line_and_children(BufferLine* line) {
    if line == null return;

    free_child_lines(line.child);
    line.child = null;
    free_line(line);
}


// Temporary allocation (resets every frame)
void* temp_allocate(u64 size) {
    // Pad out the size to make sure allocations remain 8-byte aligned
    padding := size % 8;
    if padding size += 8 - padding;

    cursor := temporary_buffer_cursor;
    assert(cursor + size < temp_buffer_size);

    while compare_exchange(&temporary_buffer_cursor, cursor + size, cursor) != cursor {
        cursor = temporary_buffer_cursor;
        assert(cursor + size < temp_buffer_size);
    }

    return &temporary_buffer[cursor];
}

bool can_temp_allocate(u64 size) {
    padding := size % 8;
    if padding size += 8 - padding;

    cursor := temporary_buffer_cursor;
    return cursor + size < temp_buffer_size;
}

Array<T> temp_allocate_array<T>(u32 length) {
    array: Array<T>;
    array.length = length;
    array.data = temp_allocate(length * size_of(T));
    return array;
}

reset_temp_buffer() #inline {
    temporary_buffer_cursor = 0;
}

bool is_small_allocation(void* pointer) {
    return is_in_fixed_arena(&tiny_arena, pointer) || is_in_fixed_arena(&small_arena, pointer);
}

#private


temp_buffer_size := 50 * 1024 * 1024; #const
temporary_buffer: CArray<u8>[temp_buffer_size];
temporary_buffer_cursor := 0;


// Fixed-size small arenas (lock-free ABA-safe Treiber stack + CAS bump cursor)
tiny_block_size: u64 = 64; #const
tiny_block_count: u32 = 32768; #const

small_block_size: u64 = 256; #const
small_block_count: u32 = 16384; #const

FIXED_EMPTY_INDEX: u32 = 0xFFFFFFFF; #const

struct FixedBlockArena {
    block_size: u64;
    size: u32;
    bump_index: u32;
    free_head: u64; // high 32 bits = ABA tag, low 32 bits = slot index
    data: void*;
    data_end: u64;
}

tiny_arena: FixedBlockArena;
small_arena: FixedBlockArena;

init_fixed_arena(FixedBlockArena* arena, u64 block_size, u32 count) {
    allocation_size := block_size * count;

    arena.block_size = block_size;
    arena.size = count;
    arena.bump_index = 0;
    arena.free_head = cast(u64, FIXED_EMPTY_INDEX);
    arena.data = allocate_memory(allocation_size);
    arena.data_end = cast(u64, arena.data) + allocation_size;
}

bool is_in_fixed_arena(FixedBlockArena* arena, void* pointer) #inline {
    address := cast(u64, pointer);
    return address >= cast(u64, arena.data) && address < arena.data_end;
}

bool, void* try_fixed_allocation(FixedBlockArena* arena) {
    block_size := arena.block_size;

    // Fast path: pop from lock-free free list
    while true {
        head := arena.free_head;
        index := cast(u32, head & 0xFFFFFFFF);
        if index == FIXED_EMPTY_INDEX break;

        tag := head >> 32;
        pointer := arena.data + (cast(u64, index) * block_size);
        next_slot := cast(u32*, pointer);
        next_index := *next_slot;

        new_head := ((tag + 1) << 32) | cast(u64, next_index);
        if compare_exchange(&arena.free_head, new_head, head) == head {
            clear_memory(pointer, block_size);
            return true, pointer;
        }
    }

    // Slow path: bump-allocate an uninitialized slot
    while true {
        index := arena.bump_index;
        if index >= arena.size break;

        if compare_exchange(&arena.bump_index, index + 1, index) == index {
            pointer := arena.data + (cast(u64, index) * block_size);
            clear_memory(pointer, block_size);
            return true, pointer;
        }
    }

    return false, null;
}

free_fixed_allocation(FixedBlockArena* arena, void* pointer) {
    index := cast(u32, (cast(u64, pointer) - cast(u64, arena.data)) / arena.block_size);
    slot := cast(u32*, pointer);

    while true {
        head := arena.free_head;
        old_index := cast(u32, head & 0xFFFFFFFF);
        tag := head >> 32;

        *slot = old_index;
        new_head := ((tag + 1) << 32) | cast(u64, index);
        if compare_exchange(&arena.free_head, new_head, head) == head {
            return;
        }
    }
}


// General allocation (lock-free segregated power-of-2 Treiber stacks + CAS arena bump)
struct MemoryBlock {
    size: u64;
    id: u32;
    next_id: u32;
    bin: u32;
    __pad0: u32;
    __pad1: u64;
}

struct Arena {
    initializing: bool;
    initialized: bool;
    data: void*;
    size: u64;
    cursor: u64;
}

default_arena_size: u64 = 50 * 1024 * 1024; #const
MAX_GENERAL_ARENAS: u32 = 1024; #const
GENERAL_BIN_COUNT: u32 = 10; #const
MAX_POOLED_BLOCK_SIZE: u64 = 256 * 1024; #const
DIRECT_OS_BIN: u32 = 0xFFFFFFFF; #const
BLOCK_EMPTY_ID: u32 = 0xFFFFFFFF; #const

general_arenas: CArray<Arena>[MAX_GENERAL_ARENAS];
active_general_arena_index: u32;
general_bin_heads: CArray<u64>[GENERAL_BIN_COUNT];

init_general_allocator() {
    each i in GENERAL_BIN_COUNT {
        general_bin_heads[i] = cast(u64, BLOCK_EMPTY_ID);
    }
    active_general_arena_index = 0;
}

u32 get_size_bin(u64 size) #inline {
    bin: u32 = 0;
    limit: u64 = 512;
    while bin < GENERAL_BIN_COUNT - 1 && size > limit {
        limit <<= 1;
        bin++;
    }
    return bin;
}

u64 get_bin_block_size(u32 bin) #inline {
    return cast(u64, 512) << bin;
}

MemoryBlock* decode_block_id(u32 id) #inline {
    arena_index := id >> 22;
    offset := cast(u64, id & 0x3FFFFF) << 4;
    return cast(MemoryBlock*, general_arenas[arena_index].data + offset);
}

MemoryBlock* pop_free_block(u32 bin) #inline {
    head_pointer := &general_bin_heads[bin];
    while true {
        head := *head_pointer;
        id := cast(u32, head & 0xFFFFFFFF);
        if id == BLOCK_EMPTY_ID return null;

        tag := head >> 32;
        block := decode_block_id(id);
        next_id := block.next_id;

        new_head := ((tag + 1) << 32) | cast(u64, next_id);
        if compare_exchange(head_pointer, new_head, head) == head {
            return block;
        }
    }

    return null;
}

MemoryBlock* allocate_from_general_arena(u64 block_size, u32 bin) {
    total_size := size_of(MemoryBlock) + block_size;
    i: u32 = active_general_arena_index;

    while i < MAX_GENERAL_ARENAS {
        arena := &general_arenas[i];

        if !arena.initialized {
            if !arena.initializing && compare_exchange(&arena.initializing, true, false) == false {
                arena.data = allocate_memory(default_arena_size);
                arena.size = default_arena_size;
                arena.cursor = 0;
                arena.initialized = true;
            }
            else {
                while !arena.initialized {}
            }
        }

        while true {
            cursor := arena.cursor;
            if cursor + total_size > arena.size break;

            if compare_exchange(&arena.cursor, cursor + total_size, cursor) == cursor {
                block: MemoryBlock* = arena.data + cursor;
                block.size = block_size;
                block.id = (i << 22) | cast(u32, cursor >> 4);
                block.next_id = BLOCK_EMPTY_ID;
                block.bin = bin;
                return block;
            }
        }

        if arena.cursor + size_of(MemoryBlock) + 512 > arena.size && active_general_arena_index == i {
            compare_exchange(&active_general_arena_index, i + 1, i);
        }
        i++;
    }

    assert(false, "Unable to allocate new general arena");
    return null;
}

free_memory_block(MemoryBlock* block) {
    assert(block != null);

    if block.bin == DIRECT_OS_BIN {
        free_memory(block, size_of(MemoryBlock) + block.size);
        return;
    }

    bin := block.bin;
    head_pointer := &general_bin_heads[bin];
    id := block.id;

    while true {
        head := *head_pointer;
        old_id := cast(u32, head & 0xFFFFFFFF);
        tag := head >> 32;

        block.next_id = old_id;
        new_head := ((tag + 1) << 32) | cast(u64, id);
        if compare_exchange(head_pointer, new_head, head) == head {
            return;
        }
    }
}

// Line allocation
struct LineArena {
    initializing: bool;
    initialized: bool;
    index: u8;
    bump_index: u32;
    data: void*;
}

LINE_EMPTY_ID: u32 = 0xFFFFFFFF; #const

line_arenas: Array<LineArena>;
active_line_arena_index: u32;
line_free_head: u64;

init_line_allocator() {
    line_free_head = cast(u64, LINE_EMPTY_ID);
    active_line_arena_index = 0;
    array_resize(&line_arenas, 0x100, allocate);
}
