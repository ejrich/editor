init_simd() {
    simd_avx512_enabled = detect_avx512_support();
}

bool is_avx512_enabled() #inline {
    return simd_avx512_enabled;
}

s64 simd_find_byte(u8* data, u64 length, u8 target) {
    if length == 0 return -1;

    if simd_avx512_enabled {
        return find_byte_avx512(data, length, target);
    }

    return find_byte_avx2(data, length, target);
}

s64 simd_find_byte_reverse(u8* data, u64 length, u8 target) {
    if length == 0 return -1;

    if simd_avx512_enabled {
        return find_byte_reverse_avx512(data, length, target);
    }

    return find_byte_reverse_avx2(data, length, target);
}

u64 simd_count_byte(u8* data, u64 length, u8 target) {
    if length == 0 return 0;

    if simd_avx512_enabled {
        return count_byte_avx512(data, length, target);
    }

    return count_byte_avx2(data, length, target);
}

bool simd_contains_zero_byte(u8* data, u64 length) #inline {
    return simd_find_byte(data, length, 0) >= 0;
}

s64 simd_find_byte_case_insensitive(u8* data, u64 length, u8 lower_target) {
    if length == 0 return -1;

    if lower_target < 'a' || lower_target > 'z' {
        return simd_find_byte(data, length, lower_target);
    }

    if simd_avx512_enabled {
        return find_ascii_letter_case_insensitive_avx512(data, length, lower_target);
    }

    return find_ascii_letter_case_insensitive_avx2(data, length, lower_target);
}

s64 simd_find_substring(u8* haystack, u64 haystack_length, u8* needle, u64 needle_length) {
    if needle_length == 0 return 0;
    if needle_length > haystack_length return -1;
    if needle_length == 1 {
        return simd_find_byte(haystack, haystack_length, needle[0]);
    }

    if simd_avx512_enabled {
        return find_substring_avx512(haystack, haystack_length, needle, needle_length);
    }

    return find_substring_avx2(haystack, haystack_length, needle, needle_length);
}

s64 simd_find_substring_case_insensitive(u8* haystack, u64 haystack_length, u8* lower_needle, u64 needle_length) {
    if needle_length == 0 return 0;
    if needle_length > haystack_length return -1;

    first_char := lower_needle[0];
    if needle_length == 1 {
        return simd_find_byte_case_insensitive(haystack, haystack_length, first_char);
    }

    limit := haystack_length - needle_length + 1;
    offset: u64 = 0;

    while offset < limit {
        found := simd_find_byte_case_insensitive(haystack + offset, limit - offset, first_char);
        if found < 0 return -1;

        candidate := offset + cast(u64, found);
        matched := true;
        index: u64 = 1;
        while index < needle_length {
            if to_lowercase(haystack[candidate + index]) != lower_needle[index] {
                matched = false;
                break;
            }
            index++;
        }

        if matched return cast(s64, candidate);
        offset = candidate + 1;
    }

    return -1;
}


#private


simd_avx512_enabled := false;

bool detect_avx512_support() {
    features := get_cpu_features();
    required := CpuFeatures.AVX512F | CpuFeatures.AVX512BW;
    return (features & required) == required;
}

simd_vzeroupper() #inline {
    asm { vzeroupper; }
}

u32 count_trailing_zeros_u32(u32 value) #inline {
    result: u32;
    result_pointer := &result;
    asm {
        in rdi, result_pointer;
        in rsi, value;
        vmovq xmm5, rax;
        tzcnt eax, esi;
        mov [rdi], eax;
        vmovq rax, xmm5;
    }
    return result;
}

u64 count_trailing_zeros_u64(u64 value) #inline {
    result: u64;
    result_pointer := &result;
    asm {
        in rdi, result_pointer;
        in rsi, value;
        vmovq xmm5, rax;
        tzcnt rax, rsi;
        mov [rdi], rax;
        vmovq rax, xmm5;
    }
    return result;
}

u32 highest_set_bit_u32(u32 value) #inline {
    result: u32;
    result_pointer := &result;
    asm {
        in rdi, result_pointer;
        in rsi, value;
        vmovq xmm5, rax;
        bsr eax, esi;
        mov [rdi], eax;
        vmovq rax, xmm5;
    }
    return result;
}

u64 highest_set_bit_u64(u64 value) #inline {
    result: u64;
    result_pointer := &result;
    asm {
        in rdi, result_pointer;
        in rsi, value;
        vmovq xmm5, rax;
        bsr rax, rsi;
        mov [rdi], rax;
        vmovq rax, xmm5;
    }
    return result;
}

u32 population_count_u32(u32 value) #inline {
    result: u32;
    result_pointer := &result;
    asm {
        in rdi, result_pointer;
        in rsi, value;
        vmovq xmm5, rax;
        popcnt eax, esi;
        mov [rdi], eax;
        vmovq rax, xmm5;
    }
    return result;
}

u64 population_count_u64(u64 value) #inline {
    result: u64;
    result_pointer := &result;
    asm {
        in rdi, result_pointer;
        in rsi, value;
        vmovq xmm5, rax;
        popcnt rax, rsi;
        mov [rdi], rax;
        vmovq rax, xmm5;
    }
    return result;
}

fill_broadcast_32(u64* broadcast, u8 value) #inline {
    pattern := cast(u64, value) * 0x0101010101010101;
    broadcast[0] = pattern;
    broadcast[1] = pattern;
    broadcast[2] = pattern;
    broadcast[3] = pattern;
}

fill_broadcast_64(u64* broadcast, u8 value) #inline {
    pattern := cast(u64, value) * 0x0101010101010101;
    broadcast[0] = pattern;
    broadcast[1] = pattern;
    broadcast[2] = pattern;
    broadcast[3] = pattern;
    broadcast[4] = pattern;
    broadcast[5] = pattern;
    broadcast[6] = pattern;
    broadcast[7] = pattern;
}

bool bytes_equal(u8* first, u8* second, u64 length) #inline {
    index: u64 = 0;
    while index + 8 <= length {
        if *cast(u64*, first + index) != *cast(u64*, second + index) return false;
        index += 8;
    }
    while index < length {
        if first[index] != second[index] return false;
        index++;
    }
    return true;
}

// AVX2 primitives (4x unrolled 128-byte fast path + 32-byte tail)

u32 avx2_compare_equal_mask(u8* data, u8* broadcast) #inline {
    mask: u32;
    mask_pointer := &mask;
    asm {
        in rdi, data;
        in rsi, broadcast;
        in rdx, mask_pointer;
        vmovq xmm5, rax;
        vmovdqu ymm0, [rsi];
        vmovdqu ymm1, [rdi];
        vpcmpeqb ymm1, ymm1, ymm0;
        vpmovmskb eax, ymm1;
        mov [rdx], eax;
        vmovq rax, xmm5;
    }
    return mask;
}

u32 avx2_compare_equal_any_mask_128(u8* data, u8* broadcast) #inline {
    mask: u32;
    mask_pointer := &mask;
    asm {
        in rdi, data;
        in rsi, broadcast;
        in rdx, mask_pointer;
        vmovq xmm5, rax;
        vmovdqu ymm0, [rsi];
        vmovdqu ymm1, [rdi];
        add rdi, 32;
        vmovdqu ymm2, [rdi];
        add rdi, 32;
        vmovdqu ymm3, [rdi];
        add rdi, 32;
        vmovdqu ymm4, [rdi];
        sub rdi, 96;
        vpcmpeqb ymm1, ymm1, ymm0;
        vpcmpeqb ymm2, ymm2, ymm0;
        vpcmpeqb ymm3, ymm3, ymm0;
        vpcmpeqb ymm4, ymm4, ymm0;
        vpor ymm1, ymm1, ymm2;
        vpor ymm3, ymm3, ymm4;
        vpor ymm1, ymm1, ymm3;
        vpmovmskb eax, ymm1;
        mov [rdx], eax;
        vmovq rax, xmm5;
    }
    return mask;
}

avx2_count_equal_128(u8* data, u8* broadcast, u64* count) #inline {
    asm {
        in rdi, data;
        in rsi, broadcast;
        in rdx, count;
        vmovq xmm5, rax;
        vmovdqu ymm0, [rsi];
        vmovdqu ymm1, [rdi];
        add rdi, 32;
        vmovdqu ymm2, [rdi];
        add rdi, 32;
        vmovdqu ymm3, [rdi];
        add rdi, 32;
        vmovdqu ymm4, [rdi];
        sub rdi, 96;
        vpcmpeqb ymm1, ymm1, ymm0;
        vpcmpeqb ymm2, ymm2, ymm0;
        vpcmpeqb ymm3, ymm3, ymm0;
        vpcmpeqb ymm4, ymm4, ymm0;
        vpmovmskb eax, ymm1;
        popcnt eax, eax;
        add [rdx], rax;
        vpmovmskb eax, ymm2;
        popcnt eax, eax;
        add [rdx], rax;
        vpmovmskb eax, ymm3;
        popcnt eax, eax;
        add [rdx], rax;
        vpmovmskb eax, ymm4;
        popcnt eax, eax;
        add [rdx], rax;
        vmovq rax, xmm5;
    }
}

u32 avx2_compare_equal_pair_mask(u8* first_data, u8* last_data, u8* first_broadcast, u8* last_broadcast) #inline {
    mask: u32;
    mask_pointer := &mask;
    asm {
        in rdi, first_data;
        in rsi, last_data;
        in rdx, first_broadcast;
        in rcx, last_broadcast;
        in r8, mask_pointer;
        vmovq xmm5, rax;
        vmovdqu ymm0, [rdx];
        vmovdqu ymm1, [rcx];
        vmovdqu ymm2, [rdi];
        vmovdqu ymm3, [rsi];
        vpcmpeqb ymm2, ymm2, ymm0;
        vpcmpeqb ymm3, ymm3, ymm1;
        vpand ymm2, ymm2, ymm3;
        vpmovmskb eax, ymm2;
        mov [r8], eax;
        vmovq rax, xmm5;
    }
    return mask;
}

u32 avx2_compare_equal_pair_any_mask_128(u8* first_data, u8* last_data, u8* first_broadcast, u8* last_broadcast) #inline {
    mask: u32;
    mask_pointer := &mask;
    asm {
        in rdi, first_data;
        in rsi, last_data;
        in rdx, first_broadcast;
        in rcx, last_broadcast;
        in r8, mask_pointer;
        vmovq xmm5, rax;
        vmovdqu ymm0, [rdx];
        vmovdqu ymm1, [rcx];

        vmovdqu ymm2, [rdi];
        vmovdqu ymm4, [rsi];
        vpcmpeqb ymm2, ymm2, ymm0;
        vpcmpeqb ymm4, ymm4, ymm1;
        vpand ymm2, ymm2, ymm4;

        add rdi, 32;
        add rsi, 32;
        vmovdqu ymm3, [rdi];
        vmovdqu ymm4, [rsi];
        vpcmpeqb ymm3, ymm3, ymm0;
        vpcmpeqb ymm4, ymm4, ymm1;
        vpand ymm3, ymm3, ymm4;
        vpor ymm2, ymm2, ymm3;

        add rdi, 32;
        add rsi, 32;
        vmovdqu ymm3, [rdi];
        vmovdqu ymm4, [rsi];
        vpcmpeqb ymm3, ymm3, ymm0;
        vpcmpeqb ymm4, ymm4, ymm1;
        vpand ymm3, ymm3, ymm4;
        vpor ymm2, ymm2, ymm3;

        add rdi, 32;
        add rsi, 32;
        vmovdqu ymm3, [rdi];
        vmovdqu ymm4, [rsi];
        vpcmpeqb ymm3, ymm3, ymm0;
        vpcmpeqb ymm4, ymm4, ymm1;
        vpand ymm3, ymm3, ymm4;
        vpor ymm2, ymm2, ymm3;

        sub rdi, 96;
        sub rsi, 96;
        vpmovmskb eax, ymm2;
        mov [r8], eax;
        vmovq rax, xmm5;
    }
    return mask;
}

u32 avx2_compare_case_insensitive_mask(u8* data, u8* lower_broadcast, u8* bit_broadcast) #inline {
    mask: u32;
    mask_pointer := &mask;
    asm {
        in rdi, data;
        in rsi, lower_broadcast;
        in rdx, bit_broadcast;
        in rcx, mask_pointer;
        vmovq xmm5, rax;
        vmovdqu ymm0, [rsi];
        vmovdqu ymm1, [rdx];
        vmovdqu ymm2, [rdi];
        vpor ymm2, ymm2, ymm1;
        vpcmpeqb ymm2, ymm2, ymm0;
        vpmovmskb eax, ymm2;
        mov [rcx], eax;
        vmovq rax, xmm5;
    }
    return mask;
}

u32 avx2_compare_case_insensitive_any_mask_128(u8* data, u8* lower_broadcast, u8* bit_broadcast) #inline {
    mask: u32;
    mask_pointer := &mask;
    asm {
        in rdi, data;
        in rsi, lower_broadcast;
        in rdx, bit_broadcast;
        in rcx, mask_pointer;
        vmovq xmm5, rax;
        vmovdqu ymm0, [rsi];
        vmovdqu ymm1, [rdx];

        vmovdqu ymm2, [rdi];
        vpor ymm2, ymm2, ymm1;
        vpcmpeqb ymm2, ymm2, ymm0;

        add rdi, 32;
        vmovdqu ymm3, [rdi];
        vpor ymm3, ymm3, ymm1;
        vpcmpeqb ymm3, ymm3, ymm0;
        vpor ymm2, ymm2, ymm3;

        add rdi, 32;
        vmovdqu ymm3, [rdi];
        vpor ymm3, ymm3, ymm1;
        vpcmpeqb ymm3, ymm3, ymm0;
        vpor ymm2, ymm2, ymm3;

        add rdi, 32;
        vmovdqu ymm3, [rdi];
        vpor ymm3, ymm3, ymm1;
        vpcmpeqb ymm3, ymm3, ymm0;
        vpor ymm2, ymm2, ymm3;

        sub rdi, 96;
        vpmovmskb eax, ymm2;
        mov [rcx], eax;
        vmovq rax, xmm5;
    }
    return mask;
}

s64 find_byte_avx2(u8* data, u64 length, u8 target) {
    index: u64 = 0;

    if length >= 32 {
        broadcast: CArray<u64>[4];
        fill_broadcast_32(&broadcast, target);
        broadcast_pointer := cast(u8*, &broadcast[0]);

        while index + 128 <= length {
            if avx2_compare_equal_any_mask_128(data + index, broadcast_pointer) != 0 {
                break;
            }
            index += 128;
        }

        while index + 32 <= length {
            mask := avx2_compare_equal_mask(data + index, broadcast_pointer);
            if mask != 0 {
                simd_vzeroupper();
                return cast(s64, index + count_trailing_zeros_u32(mask));
            }
            index += 32;
        }

        simd_vzeroupper();
    }

    while index < length {
        if data[index] == target return cast(s64, index);
        index++;
    }

    return -1;
}

s64 find_byte_reverse_avx2(u8* data, u64 length, u8 target) {
    remaining := length;

    if remaining >= 32 {
        broadcast: CArray<u64>[4];
        fill_broadcast_32(&broadcast, target);
        broadcast_pointer := cast(u8*, &broadcast[0]);

        while remaining >= 128 {
            if avx2_compare_equal_any_mask_128(data + remaining - 128, broadcast_pointer) != 0 {
                break;
            }
            remaining -= 128;
        }

        while remaining >= 32 {
            remaining -= 32;
            mask := avx2_compare_equal_mask(data + remaining, broadcast_pointer);
            if mask != 0 {
                simd_vzeroupper();
                return cast(s64, remaining + highest_set_bit_u32(mask));
            }
        }

        simd_vzeroupper();
    }

    while remaining > 0 {
        remaining--;
        if data[remaining] == target return cast(s64, remaining);
    }

    return -1;
}

u64 count_byte_avx2(u8* data, u64 length, u8 target) {
    count: u64 = 0;
    index: u64 = 0;

    if length >= 32 {
        broadcast: CArray<u64>[4];
        fill_broadcast_32(&broadcast, target);
        broadcast_pointer := cast(u8*, &broadcast[0]);

        while index + 128 <= length {
            avx2_count_equal_128(data + index, broadcast_pointer, &count);
            index += 128;
        }

        while index + 32 <= length {
            mask := avx2_compare_equal_mask(data + index, broadcast_pointer);
            if mask != 0 {
                count += cast(u64, population_count_u32(mask));
            }
            index += 32;
        }

        simd_vzeroupper();
    }

    while index < length {
        if data[index] == target count++;
        index++;
    }

    return count;
}

s64 find_ascii_letter_case_insensitive_avx2(u8* data, u64 length, u8 lower_target) {
    index: u64 = 0;

    if length >= 32 {
        lower_broadcast: CArray<u64>[4];
        bit_broadcast: CArray<u64>[4];
        fill_broadcast_32(&lower_broadcast, lower_target);
        fill_broadcast_32(&bit_broadcast, cast(u8, 0x20));
        lower_broadcast_pointer := cast(u8*, &lower_broadcast[0]);
        bit_broadcast_pointer := cast(u8*, &bit_broadcast[0]);

        while index + 128 <= length {
            if avx2_compare_case_insensitive_any_mask_128(data + index, lower_broadcast_pointer, bit_broadcast_pointer) != 0 {
                break;
            }
            index += 128;
        }

        while index + 32 <= length {
            mask := avx2_compare_case_insensitive_mask(data + index, lower_broadcast_pointer, bit_broadcast_pointer);
            if mask != 0 {
                simd_vzeroupper();
                return cast(s64, index + count_trailing_zeros_u32(mask));
            }
            index += 32;
        }

        simd_vzeroupper();
    }

    while index < length {
        if (data[index] | 0x20) == lower_target return cast(s64, index);
        index++;
    }

    return -1;
}

s64 find_substring_avx2(u8* haystack, u64 haystack_length, u8* needle, u64 needle_length) {
    first_char := needle[0];
    last_offset := needle_length - 1;
    last_char := needle[last_offset];
    middle_length := needle_length - 2;
    limit := haystack_length - needle_length + 1;
    index: u64 = 0;

    if limit >= 32 {
        first_broadcast: CArray<u64>[4];
        last_broadcast: CArray<u64>[4];
        fill_broadcast_32(&first_broadcast, first_char);
        fill_broadcast_32(&last_broadcast, last_char);
        first_broadcast_pointer := cast(u8*, &first_broadcast[0]);
        last_broadcast_pointer := cast(u8*, &last_broadcast[0]);

        while index + 128 <= limit {
            if avx2_compare_equal_pair_any_mask_128(haystack + index, haystack + index + last_offset, first_broadcast_pointer, last_broadcast_pointer) != 0 {
                chunk_end := index + 128;
                chunk_index := index;
                while chunk_index < chunk_end {
                    mask := avx2_compare_equal_pair_mask(haystack + chunk_index, haystack + chunk_index + last_offset, first_broadcast_pointer, last_broadcast_pointer);
                    while mask != 0 {
                        bit := count_trailing_zeros_u32(mask);
                        candidate := chunk_index + cast(u64, bit);
                        if middle_length == 0 || bytes_equal(haystack + candidate + 1, needle + 1, middle_length) {
                            simd_vzeroupper();
                            return cast(s64, candidate);
                        }
                        mask &= mask - 1;
                    }
                    chunk_index += 32;
                }
            }
            index += 128;
        }

        while index + 32 <= limit {
            mask := avx2_compare_equal_pair_mask(haystack + index, haystack + index + last_offset, first_broadcast_pointer, last_broadcast_pointer);
            while mask != 0 {
                bit := count_trailing_zeros_u32(mask);
                candidate := index + cast(u64, bit);
                if middle_length == 0 || bytes_equal(haystack + candidate + 1, needle + 1, middle_length) {
                    simd_vzeroupper();
                    return cast(s64, candidate);
                }
                mask &= mask - 1;
            }
            index += 32;
        }

        simd_vzeroupper();
    }

    while index < limit {
        if haystack[index] == first_char && haystack[index + last_offset] == last_char {
            if middle_length == 0 || bytes_equal(haystack + index + 1, needle + 1, middle_length) {
                return cast(s64, index);
            }
        }
        index++;
    }

    return -1;
}

// AVX-512 primitives (4x unrolled 256-byte fast path + 64-byte tail, requires AVX512F + AVX512BW)

u64 avx512_compare_equal_mask(u8* data, u8* broadcast) #inline {
    mask: u64;
    mask_pointer := &mask;
    asm {
        in rdi, data;
        in rsi, broadcast;
        in rdx, mask_pointer;
        vmovq xmm5, rax;
        vmovdqu64 zmm0, [rsi];
        vmovdqu8 zmm1, [rdi];
        vpcmpb k1, zmm1, zmm0, 0;
        kmovq rax, k1;
        mov [rdx], rax;
        vmovq rax, xmm5;
    }
    return mask;
}

u64 avx512_compare_equal_any_mask_256(u8* data, u8* broadcast) #inline {
    mask: u64;
    mask_pointer := &mask;
    asm {
        in rdi, data;
        in rsi, broadcast;
        in rdx, mask_pointer;
        vmovq xmm5, rax;
        vmovdqu64 zmm0, [rsi];
        vmovdqu8 zmm1, [rdi];
        add rdi, 64;
        vmovdqu8 zmm2, [rdi];
        add rdi, 64;
        vmovdqu8 zmm3, [rdi];
        add rdi, 64;
        vmovdqu8 zmm4, [rdi];
        sub rdi, 192;
        vpcmpb k1, zmm1, zmm0, 0;
        vpcmpb k2, zmm2, zmm0, 0;
        vpcmpb k3, zmm3, zmm0, 0;
        vpcmpb k4, zmm4, zmm0, 0;
        korq k1, k1, k2;
        korq k3, k3, k4;
        korq k1, k1, k3;
        kmovq rax, k1;
        mov [rdx], rax;
        vmovq rax, xmm5;
    }
    return mask;
}

avx512_count_equal_256(u8* data, u8* broadcast, u64* count) #inline {
    asm {
        in rdi, data;
        in rsi, broadcast;
        in rdx, count;
        vmovq xmm5, rax;
        vmovdqu64 zmm0, [rsi];
        vmovdqu8 zmm1, [rdi];
        add rdi, 64;
        vmovdqu8 zmm2, [rdi];
        add rdi, 64;
        vmovdqu8 zmm3, [rdi];
        add rdi, 64;
        vmovdqu8 zmm4, [rdi];
        sub rdi, 192;
        vpcmpb k1, zmm1, zmm0, 0;
        vpcmpb k2, zmm2, zmm0, 0;
        vpcmpb k3, zmm3, zmm0, 0;
        vpcmpb k4, zmm4, zmm0, 0;
        kmovq rax, k1;
        popcnt rax, rax;
        add [rdx], rax;
        kmovq rax, k2;
        popcnt rax, rax;
        add [rdx], rax;
        kmovq rax, k3;
        popcnt rax, rax;
        add [rdx], rax;
        kmovq rax, k4;
        popcnt rax, rax;
        add [rdx], rax;
        vmovq rax, xmm5;
    }
}

u64 avx512_compare_equal_pair_mask(u8* first_data, u8* last_data, u8* first_broadcast, u8* last_broadcast) #inline {
    mask: u64;
    mask_pointer := &mask;
    asm {
        in rdi, first_data;
        in rsi, last_data;
        in rdx, first_broadcast;
        in rcx, last_broadcast;
        in r8, mask_pointer;
        vmovq xmm5, rax;
        vmovdqu64 zmm0, [rdx];
        vmovdqu64 zmm1, [rcx];
        vmovdqu8 zmm2, [rdi];
        vmovdqu8 zmm3, [rsi];
        vpcmpb k1, zmm2, zmm0, 0;
        vpcmpb k2, zmm3, zmm1, 0;
        kandq k1, k1, k2;
        kmovq rax, k1;
        mov [r8], rax;
        vmovq rax, xmm5;
    }
    return mask;
}

u64 avx512_compare_equal_pair_any_mask_256(u8* first_data, u8* last_data, u8* first_broadcast, u8* last_broadcast) #inline {
    mask: u64;
    mask_pointer := &mask;
    asm {
        in rdi, first_data;
        in rsi, last_data;
        in rdx, first_broadcast;
        in rcx, last_broadcast;
        in r8, mask_pointer;
        vmovq xmm5, rax;
        vmovdqu64 zmm0, [rdx];
        vmovdqu64 zmm1, [rcx];

        vmovdqu8 zmm2, [rdi];
        vmovdqu8 zmm3, [rsi];
        vpcmpb k1, zmm2, zmm0, 0;
        vpcmpb k3, zmm3, zmm1, 0;
        kandq k1, k1, k3;

        add rdi, 64;
        add rsi, 64;
        vmovdqu8 zmm2, [rdi];
        vmovdqu8 zmm3, [rsi];
        vpcmpb k2, zmm2, zmm0, 0;
        vpcmpb k3, zmm3, zmm1, 0;
        kandq k2, k2, k3;
        korq k1, k1, k2;

        add rdi, 64;
        add rsi, 64;
        vmovdqu8 zmm2, [rdi];
        vmovdqu8 zmm3, [rsi];
        vpcmpb k2, zmm2, zmm0, 0;
        vpcmpb k3, zmm3, zmm1, 0;
        kandq k2, k2, k3;
        korq k1, k1, k2;

        add rdi, 64;
        add rsi, 64;
        vmovdqu8 zmm2, [rdi];
        vmovdqu8 zmm3, [rsi];
        vpcmpb k2, zmm2, zmm0, 0;
        vpcmpb k3, zmm3, zmm1, 0;
        kandq k2, k2, k3;
        korq k1, k1, k2;

        sub rdi, 192;
        sub rsi, 192;
        kmovq rax, k1;
        mov [r8], rax;
        vmovq rax, xmm5;
    }
    return mask;
}

u64 avx512_compare_case_insensitive_mask(u8* data, u8* lower_broadcast, u8* bit_broadcast) #inline {
    mask: u64;
    mask_pointer := &mask;
    asm {
        in rdi, data;
        in rsi, lower_broadcast;
        in rdx, bit_broadcast;
        in rcx, mask_pointer;
        vmovq xmm5, rax;
        vmovdqu64 zmm0, [rsi];
        vmovdqu64 zmm1, [rdx];
        vmovdqu8 zmm2, [rdi];
        vpord zmm2, zmm2, zmm1;
        vpcmpb k1, zmm2, zmm0, 0;
        kmovq rax, k1;
        mov [rcx], rax;
        vmovq rax, xmm5;
    }
    return mask;
}

u64 avx512_compare_case_insensitive_any_mask_256(u8* data, u8* lower_broadcast, u8* bit_broadcast) #inline {
    mask: u64;
    mask_pointer := &mask;
    asm {
        in rdi, data;
        in rsi, lower_broadcast;
        in rdx, bit_broadcast;
        in rcx, mask_pointer;
        vmovq xmm5, rax;
        vmovdqu64 zmm0, [rsi];
        vmovdqu64 zmm1, [rdx];

        vmovdqu8 zmm2, [rdi];
        vpord zmm2, zmm2, zmm1;
        vpcmpb k1, zmm2, zmm0, 0;

        add rdi, 64;
        vmovdqu8 zmm2, [rdi];
        vpord zmm2, zmm2, zmm1;
        vpcmpb k2, zmm2, zmm0, 0;
        korq k1, k1, k2;

        add rdi, 64;
        vmovdqu8 zmm2, [rdi];
        vpord zmm2, zmm2, zmm1;
        vpcmpb k2, zmm2, zmm0, 0;
        korq k1, k1, k2;

        add rdi, 64;
        vmovdqu8 zmm2, [rdi];
        vpord zmm2, zmm2, zmm1;
        vpcmpb k2, zmm2, zmm0, 0;
        korq k1, k1, k2;

        sub rdi, 192;
        kmovq rax, k1;
        mov [rcx], rax;
        vmovq rax, xmm5;
    }
    return mask;
}

s64 find_byte_avx512(u8* data, u64 length, u8 target) {
    index: u64 = 0;

    if length >= 64 {
        broadcast: CArray<u64>[8];
        fill_broadcast_64(&broadcast, target);
        broadcast_pointer := cast(u8*, &broadcast[0]);

        while index + 256 <= length {
            if avx512_compare_equal_any_mask_256(data + index, broadcast_pointer) != 0 {
                break;
            }
            index += 256;
        }

        while index + 64 <= length {
            mask := avx512_compare_equal_mask(data + index, broadcast_pointer);
            if mask != 0 {
                simd_vzeroupper();
                return cast(s64, index + count_trailing_zeros_u64(mask));
            }
            index += 64;
        }

        simd_vzeroupper();
    }

    if length - index >= 32 {
        tail := find_byte_avx2(data + index, length - index, target);
        if tail >= 0 return cast(s64, index) + tail;
        return -1;
    }

    while index < length {
        if data[index] == target return cast(s64, index);
        index++;
    }

    return -1;
}

s64 find_byte_reverse_avx512(u8* data, u64 length, u8 target) {
    remaining := length;

    if remaining >= 64 {
        broadcast: CArray<u64>[8];
        fill_broadcast_64(&broadcast, target);
        broadcast_pointer := cast(u8*, &broadcast[0]);

        while remaining >= 256 {
            if avx512_compare_equal_any_mask_256(data + remaining - 256, broadcast_pointer) != 0 {
                break;
            }
            remaining -= 256;
        }

        while remaining >= 64 {
            remaining -= 64;
            mask := avx512_compare_equal_mask(data + remaining, broadcast_pointer);
            if mask != 0 {
                simd_vzeroupper();
                return cast(s64, remaining + highest_set_bit_u64(mask));
            }
        }

        simd_vzeroupper();
    }

    if remaining >= 32 {
        return find_byte_reverse_avx2(data, remaining, target);
    }

    while remaining > 0 {
        remaining--;
        if data[remaining] == target return cast(s64, remaining);
    }

    return -1;
}

u64 count_byte_avx512(u8* data, u64 length, u8 target) {
    count: u64 = 0;
    index: u64 = 0;

    if length >= 64 {
        broadcast: CArray<u64>[8];
        fill_broadcast_64(&broadcast, target);
        broadcast_pointer := cast(u8*, &broadcast[0]);

        while index + 256 <= length {
            avx512_count_equal_256(data + index, broadcast_pointer, &count);
            index += 256;
        }

        while index + 64 <= length {
            mask := avx512_compare_equal_mask(data + index, broadcast_pointer);
            if mask != 0 {
                count += population_count_u64(mask);
            }
            index += 64;
        }

        simd_vzeroupper();
    }

    if length - index >= 32 {
        return count + count_byte_avx2(data + index, length - index, target);
    }

    while index < length {
        if data[index] == target count++;
        index++;
    }

    return count;
}

s64 find_ascii_letter_case_insensitive_avx512(u8* data, u64 length, u8 lower_target) {
    index: u64 = 0;

    if length >= 64 {
        lower_broadcast: CArray<u64>[8];
        bit_broadcast: CArray<u64>[8];
        fill_broadcast_64(&lower_broadcast, lower_target);
        fill_broadcast_64(&bit_broadcast, cast(u8, 0x20));
        lower_broadcast_pointer := cast(u8*, &lower_broadcast[0]);
        bit_broadcast_pointer := cast(u8*, &bit_broadcast[0]);

        while index + 256 <= length {
            if avx512_compare_case_insensitive_any_mask_256(data + index, lower_broadcast_pointer, bit_broadcast_pointer) != 0 {
                break;
            }
            index += 256;
        }

        while index + 64 <= length {
            mask := avx512_compare_case_insensitive_mask(data + index, lower_broadcast_pointer, bit_broadcast_pointer);
            if mask != 0 {
                simd_vzeroupper();
                return cast(s64, index + count_trailing_zeros_u64(mask));
            }
            index += 64;
        }

        simd_vzeroupper();
    }

    if length - index >= 32 {
        tail := find_ascii_letter_case_insensitive_avx2(data + index, length - index, lower_target);
        if tail >= 0 return cast(s64, index) + tail;
        return -1;
    }

    while index < length {
        if (data[index] | 0x20) == lower_target return cast(s64, index);
        index++;
    }

    return -1;
}

s64 find_substring_avx512(u8* haystack, u64 haystack_length, u8* needle, u64 needle_length) {
    first_char := needle[0];
    last_offset := needle_length - 1;
    last_char := needle[last_offset];
    middle_length := needle_length - 2;
    limit := haystack_length - needle_length + 1;
    index: u64 = 0;

    if limit >= 64 {
        first_broadcast: CArray<u64>[8];
        last_broadcast: CArray<u64>[8];
        fill_broadcast_64(&first_broadcast, first_char);
        fill_broadcast_64(&last_broadcast, last_char);
        first_broadcast_pointer := cast(u8*, &first_broadcast[0]);
        last_broadcast_pointer := cast(u8*, &last_broadcast[0]);

        while index + 256 <= limit {
            if avx512_compare_equal_pair_any_mask_256(haystack + index, haystack + index + last_offset, first_broadcast_pointer, last_broadcast_pointer) != 0 {
                chunk_end := index + 256;
                chunk_index := index;
                while chunk_index < chunk_end {
                    mask := avx512_compare_equal_pair_mask(haystack + chunk_index, haystack + chunk_index + last_offset, first_broadcast_pointer, last_broadcast_pointer);
                    while mask != 0 {
                        bit := count_trailing_zeros_u64(mask);
                        candidate := chunk_index + bit;
                        if middle_length == 0 || bytes_equal(haystack + candidate + 1, needle + 1, middle_length) {
                            simd_vzeroupper();
                            return cast(s64, candidate);
                        }
                        mask &= mask - 1;
                    }
                    chunk_index += 64;
                }
            }
            index += 256;
        }

        while index + 64 <= limit {
            mask := avx512_compare_equal_pair_mask(haystack + index, haystack + index + last_offset, first_broadcast_pointer, last_broadcast_pointer);
            while mask != 0 {
                bit := count_trailing_zeros_u64(mask);
                candidate := index + bit;
                if middle_length == 0 || bytes_equal(haystack + candidate + 1, needle + 1, middle_length) {
                    simd_vzeroupper();
                    return cast(s64, candidate);
                }
                mask &= mask - 1;
            }
            index += 64;
        }

        simd_vzeroupper();
    }

    if limit - index >= 32 {
        tail := find_substring_avx2(haystack + index, haystack_length - index, needle, needle_length);
        if tail >= 0 return cast(s64, index) + tail;
        return -1;
    }

    while index < limit {
        if haystack[index] == first_char && haystack[index + last_offset] == last_char {
            if middle_length == 0 || bytes_equal(haystack + index + 1, needle + 1, middle_length) {
                return cast(s64, index);
            }
        }
        index++;
    }

    return -1;
}
