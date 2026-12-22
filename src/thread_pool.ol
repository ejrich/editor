#import thread

// Multithreading
init_thread_pool() {
    thread_count = get_processors();
    if thread_count < 2 thread_count = 2;
    max_thread_count := thread_count - 1;

    low_priority_count := max_thread_count / 2;
    high_priority_count := max_thread_count - low_priority_count;

    // For very low core count systems, allocate at least one thread to the low priority queue
    // and use the main thread to handle the high priority queue
    if max_thread_count <= 1 {
        high_priority_count = 0;
        low_priority_count = 1;
    }

    init_work_queue(&high_priority_queue, high_priority_count);
    init_work_queue(&low_priority_queue, low_priority_count);
}

struct WorkQueue {
    start: u64;
    end: u64;
    count: u64;
    completed: u64;
    semaphore: Semaphore;
    entries: Array<QueueItem>[queue_size];
}

high_priority_queue: WorkQueue;
low_priority_queue: WorkQueue;

union JobData {
    byte: u8;
    sbyte: s8;
    ushort: u16;
    short: s16;
    uint: u32;
    int: s32;
    ulong: u64;
    long: s64;
    pointer: void*;
    string: string;
    multiple: JobDataMultiple;
}

struct JobDataMultiple {
    value1: string;
    value2: void*;
}

interface Callback(int index, JobData data)

queue_work(WorkQueue* queue, Callback callback) {
    data: JobData;
    queue_work(queue, callback, data);
}

queue_work(WorkQueue* queue, Callback callback, JobData data) {
    while true {
        position := queue.end;
        entry := &queue.entries[position & queue_mask];
        sequence := entry.sequence;
        difference := cast(s64, sequence) - cast(s64, position);

        if difference == 0 {
            if compare_exchange(&queue.end, position + 1, position) == position {
                entry.callback = callback;
                entry.data = data;
                atomic_increment(&queue.count);
                compare_exchange(&entry.sequence, position + 1, position);
                semaphore_release(&queue.semaphore);
                return;
            }
        }
        else if difference < 0 {
            sleep(1);
        }
    }
}

complete_work(WorkQueue* queue) {
    while queue.completed < queue.count
        execute_queued_item(queue, 0);

    queue.completed = 0;
    queue.count = 0;
}

thread_count: int;


#private

thread_index := 0;

init_work_queue(WorkQueue* queue, int thread_count) {
    each i in queue_size {
        if i >= queue.end {
            queue.entries[i].sequence = i;
        }
    }

    create_semaphore(&queue.semaphore, 65536, cast(u32, queue.end - queue.start));

    each i in thread_count {
        create_thread(thread_worker, queue);
    }
}

void* thread_worker(void* queue) {
    work_queue := cast(WorkQueue*, queue);
    index := atomic_increment(&thread_index);

    while true {
        if execute_queued_item(work_queue, index) {
            semaphore_wait(&work_queue.semaphore);
        }
    }
    return null;
}

queue_size := 2048; #const
queue_mask := queue_size - 1; #const

struct QueueItem {
    sequence: u64;
    callback: Callback;
    data: JobData;
}

bool execute_queued_item(WorkQueue* queue, int thread_index) {
    while true {
        position := queue.start;
        entry := &queue.entries[position & queue_mask];
        sequence := entry.sequence;
        difference := cast(s64, sequence) - cast(s64, position + 1);

        if difference == 0 {
            if compare_exchange(&queue.start, position + 1, position) == position {
                callback := entry.callback;
                data := entry.data;
                compare_exchange(&entry.sequence, position + queue_size, position + 1);

                callback(thread_index, data);
                atomic_increment(&queue.completed);

                return false;
            }
        }
        else if difference < 0 {
            return true;
        }
    }

    return true;
}
