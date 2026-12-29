#import thread

// Multithreading
init_thread_pool() {
    thread_count = get_processors();
    if thread_count < 2 thread_count = 2;
    worker_thread_count := thread_count - 1;

    init_work_queue(&work_queue, worker_thread_count);
}

struct WorkQueue {
    start: u64;
    end: u64;
    semaphore: Semaphore;
    entries: Array<QueueItem>[queue_size];
}

work_queue: WorkQueue;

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

queue_work(Callback callback) {
    data: JobData;
    queue_work(callback, data);
}

queue_work(Callback callback, JobData data) {
    spins: u32 = 0;
    while true {
        position := work_queue.end;
        entry := &work_queue.entries[position & queue_mask];
        sequence := entry.sequence;
        difference := cast(s64, sequence) - cast(s64, position);

        if difference == 0 {
            if compare_exchange(&work_queue.end, position + 1, position) == position {
                entry.callback = callback;
                entry.data = data;
                compare_exchange(&entry.sequence, position + 1, position);
                semaphore_release(&work_queue.semaphore);
                return;
            }
        }
        else if difference < 0 {
            spin_backoff(&spins);
        }
    }
}

complete_work(u32* remaining, int thread_index = 0) {
    spins: u32 = 0;
    while *remaining > 0 {
        if execute_queued_item(&work_queue, thread_index) {
            spin_backoff(&spins);
        }
        else {
            spins = 0;
        }
    }
}

spin_backoff(u32* spins) #inline {
    if *spins < 64 {
        *spins += 1;
        asm { pause; }
    }
    else if *spins < 128 {
        *spins += 1;
        #if os == OS.Windows {
            Sleep(0);
        }
        else {
            sched_yield();
        }
    }
    else {
        sleep(1);
    }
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
    queue_pointer := cast(WorkQueue*, queue);
    index := atomic_increment(&thread_index);

    while true {
        if execute_queued_item(queue_pointer, index) {
            semaphore_wait(&queue_pointer.semaphore);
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
                return false;
            }
        }
        else if difference < 0 {
            return true;
        }
    }

    return true;
}
