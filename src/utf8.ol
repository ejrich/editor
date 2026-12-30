UTF8_REPLACEMENT_CHARACTER: u32 = 0xFFFD; #const

bool is_utf8_continuation_byte(u8 byte) #inline {
    return (byte & 0xC0) == 0x80;
}

bool is_combining_mark(u32 codepoint) #inline {
    if codepoint < 0x0300 return false;
    if codepoint <= 0x036F return true;
    if codepoint == 0x0E31 || (codepoint >= 0x0E34 && codepoint <= 0x0E3A) || (codepoint >= 0x0E47 && codepoint <= 0x0E4E) return true;
    if codepoint >= 0x0591 && codepoint <= 0x05BD return true;
    if codepoint == 0x05BF || codepoint == 0x05C1 || codepoint == 0x05C2 || codepoint == 0x05C4 || codepoint == 0x05C5 || codepoint == 0x05C7 return true;
    if codepoint >= 0x135D && codepoint <= 0x135F return true;
    if codepoint >= 0x1AB0 && codepoint <= 0x1AFF return true;
    if codepoint >= 0x1DC0 && codepoint <= 0x1DFF return true;
    if codepoint >= 0x20D0 && codepoint <= 0x20FF return true;
    if codepoint >= 0xFE00 && codepoint <= 0xFE0F return true;
    if codepoint >= 0xFE20 && codepoint <= 0xFE2F return true;
    return false;
}

u32, u32 decode_utf8(string text, u64 index) {
    if index >= text.length return 0, 0;

    byte0 := text[index];
    if byte0 < 0x80 return cast(u32, byte0), 1;

    if (byte0 & 0xE0) == 0xC0 {
        if index + 1 < text.length {
            byte1 := text[index + 1];
            if is_utf8_continuation_byte(byte1) {
                codepoint := (cast(u32, byte0 & 0x1F) << 6) | cast(u32, byte1 & 0x3F);
                if codepoint >= 0x80 {
                    return codepoint, 2;
                }
            }
        }
        return UTF8_REPLACEMENT_CHARACTER, 1;
    }

    if (byte0 & 0xF0) == 0xE0 {
        if index + 2 < text.length {
            byte1 := text[index + 1];
            byte2 := text[index + 2];
            if is_utf8_continuation_byte(byte1) && is_utf8_continuation_byte(byte2) {
                codepoint := (cast(u32, byte0 & 0x0F) << 12) | (cast(u32, byte1 & 0x3F) << 6) | cast(u32, byte2 & 0x3F);
                if codepoint >= 0x800 && (codepoint < 0xD800 || codepoint > 0xDFFF) {
                    return codepoint, 3;
                }
            }
        }
        return UTF8_REPLACEMENT_CHARACTER, 1;
    }

    if (byte0 & 0xF8) == 0xF0 {
        if index + 3 < text.length {
            byte1 := text[index + 1];
            byte2 := text[index + 2];
            byte3 := text[index + 3];
            if is_utf8_continuation_byte(byte1) && is_utf8_continuation_byte(byte2) && is_utf8_continuation_byte(byte3) {
                codepoint := (cast(u32, byte0 & 0x07) << 18) | (cast(u32, byte1 & 0x3F) << 12) | (cast(u32, byte2 & 0x3F) << 6) | cast(u32, byte3 & 0x3F);
                if codepoint >= 0x10000 && codepoint <= 0x10FFFF {
                    return codepoint, 4;
                }
            }
        }
        return UTF8_REPLACEMENT_CHARACTER, 1;
    }

    return UTF8_REPLACEMENT_CHARACTER, 1;
}

u32, u32 decode_utf8(LineCharCursor* cursor, BufferLine* line, u64 index) {
    if index >= line.length return 0, 0;

    byte0 := get_char_at(cursor, line, index);
    if byte0 < 0x80 return cast(u32, byte0), 1;

    if (byte0 & 0xE0) == 0xC0 {
        if index + 1 < line.length {
            byte1 := get_char_at(cursor, line, index + 1);
            if is_utf8_continuation_byte(byte1) {
                codepoint := (cast(u32, byte0 & 0x1F) << 6) | cast(u32, byte1 & 0x3F);
                if codepoint >= 0x80 {
                    return codepoint, 2;
                }
            }
        }
        return UTF8_REPLACEMENT_CHARACTER, 1;
    }

    if (byte0 & 0xF0) == 0xE0 {
        if index + 2 < line.length {
            byte1 := get_char_at(cursor, line, index + 1);
            byte2 := get_char_at(cursor, line, index + 2);
            if is_utf8_continuation_byte(byte1) && is_utf8_continuation_byte(byte2) {
                codepoint := (cast(u32, byte0 & 0x0F) << 12) | (cast(u32, byte1 & 0x3F) << 6) | cast(u32, byte2 & 0x3F);
                if codepoint >= 0x800 && (codepoint < 0xD800 || codepoint > 0xDFFF) {
                    return codepoint, 3;
                }
            }
        }
        return UTF8_REPLACEMENT_CHARACTER, 1;
    }

    if (byte0 & 0xF8) == 0xF0 {
        if index + 3 < line.length {
            byte1 := get_char_at(cursor, line, index + 1);
            byte2 := get_char_at(cursor, line, index + 2);
            byte3 := get_char_at(cursor, line, index + 3);
            if is_utf8_continuation_byte(byte1) && is_utf8_continuation_byte(byte2) && is_utf8_continuation_byte(byte3) {
                codepoint := (cast(u32, byte0 & 0x07) << 18) | (cast(u32, byte1 & 0x3F) << 12) | (cast(u32, byte2 & 0x3F) << 6) | cast(u32, byte3 & 0x3F);
                if codepoint >= 0x10000 && codepoint <= 0x10FFFF {
                    return codepoint, 4;
                }
            }
        }
        return UTF8_REPLACEMENT_CHARACTER, 1;
    }

    return UTF8_REPLACEMENT_CHARACTER, 1;
}

u32 encode_utf8(u32 codepoint, u8* output) {
    if codepoint < 0x80 {
        output[0] = cast(u8, codepoint);
        return 1;
    }

    if codepoint < 0x800 {
        output[0] = cast(u8, 0xC0 | (codepoint >> 6));
        output[1] = cast(u8, 0x80 | (codepoint & 0x3F));
        return 2;
    }

    if codepoint < 0x10000 && (codepoint < 0xD800 || codepoint > 0xDFFF) {
        output[0] = cast(u8, 0xE0 | (codepoint >> 12));
        output[1] = cast(u8, 0x80 | ((codepoint >> 6) & 0x3F));
        output[2] = cast(u8, 0x80 | (codepoint & 0x3F));
        return 3;
    }

    if codepoint >= 0x10000 && codepoint <= 0x10FFFF {
        output[0] = cast(u8, 0xF0 | (codepoint >> 18));
        output[1] = cast(u8, 0x80 | ((codepoint >> 12) & 0x3F));
        output[2] = cast(u8, 0x80 | ((codepoint >> 6) & 0x3F));
        output[3] = cast(u8, 0x80 | (codepoint & 0x3F));
        return 4;
    }

    output[0] = 0xEF;
    output[1] = 0xBF;
    output[2] = 0xBD;
    return 3;
}

u32 utf8_next_char(string text, u32 byte_offset) {
    if byte_offset >= text.length return cast(u32, text.length);

    _, byte_length := decode_utf8(text, byte_offset);
    next := byte_offset + byte_length;
    while next < text.length {
        codepoint, mark_length := decode_utf8(text, next);
        if !is_combining_mark(codepoint) break;
        next += mark_length;
    }
    return next;
}

u32 utf8_next_char(BufferLine* line, u32 byte_offset) {
    if line == null || byte_offset >= line.length return cast(u32, line.length);

    line_cursor := init_line_char_cursor(line);
    _, byte_length := decode_utf8(&line_cursor, line, byte_offset);
    next := byte_offset + byte_length;
    while next < line.length {
        codepoint, mark_length := decode_utf8(&line_cursor, line, next);
        if !is_combining_mark(codepoint) break;
        next += mark_length;
    }
    return next;
}

u32 utf8_prev_codepoint(string text, u32 byte_offset) {
    if byte_offset == 0 return 0;
    if byte_offset > text.length byte_offset = cast(u32, text.length);

    target := byte_offset - 1;
    steps := 0;
    while target > 0 && steps < 3 && is_utf8_continuation_byte(text[target]) {
        target--;
        steps++;
    }

    _, byte_length := decode_utf8(text, target);
    if target + byte_length == byte_offset {
        return target;
    }

    return byte_offset - 1;
}

u32 utf8_prev_codepoint(BufferLine* line, u32 byte_offset) {
    if line == null || byte_offset == 0 return 0;
    if byte_offset > line.length byte_offset = cast(u32, line.length);

    target := byte_offset - 1;
    steps := 0;
    while target > 0 && steps < 3 && is_utf8_continuation_byte(get_char(line, target)) {
        target--;
        steps++;
    }

    line_cursor := init_line_char_cursor(line);
    _, byte_length := decode_utf8(&line_cursor, line, target);
    if target + byte_length == byte_offset {
        return target;
    }

    return byte_offset - 1;
}

u32 utf8_prev_char(string text, u32 byte_offset) {
    target := utf8_prev_codepoint(text, byte_offset);
    while target > 0 {
        codepoint, _ := decode_utf8(text, target);
        if !is_combining_mark(codepoint) break;
        target = utf8_prev_codepoint(text, target);
    }
    return target;
}

u32 utf8_prev_char(BufferLine* line, u32 byte_offset) {
    if line == null return 0;
    target := utf8_prev_codepoint(line, byte_offset);
    line_cursor := init_line_char_cursor(line);
    while target > 0 {
        codepoint, _ := decode_utf8(&line_cursor, line, target);
        if !is_combining_mark(codepoint) break;
        target = utf8_prev_codepoint(line, target);
    }
    return target;
}

u32 utf8_align_cursor(string text, u32 byte_offset) {
    if byte_offset >= text.length return cast(u32, text.length);

    target := byte_offset;
    steps := 0;
    while target > 0 && steps < 3 && is_utf8_continuation_byte(text[target]) {
        target--;
        steps++;
    }

    codepoint, byte_length := decode_utf8(text, target);
    if target + byte_length <= byte_offset {
        target = byte_offset;
    }

    while target > 0 {
        codepoint, byte_length = decode_utf8(text, target);
        if !is_combining_mark(codepoint) break;
        target = utf8_prev_codepoint(text, target);
    }

    return target;
}

u32 utf8_align_cursor(BufferLine* line, u32 byte_offset) {
    if line == null || byte_offset >= line.length return cast(u32, line.length);

    target := byte_offset;
    steps := 0;
    while target > 0 && steps < 3 && is_utf8_continuation_byte(get_char(line, target)) {
        target--;
        steps++;
    }

    line_cursor := init_line_char_cursor(line);
    codepoint, byte_length := decode_utf8(&line_cursor, line, target);
    if target + byte_length <= byte_offset {
        target = byte_offset;
    }

    while target > 0 {
        codepoint, byte_length = decode_utf8(&line_cursor, line, target);
        if !is_combining_mark(codepoint) break;
        target = utf8_prev_codepoint(line, target);
    }

    return target;
}

u32 utf8_char_count(string text) {
    count: u32 = 0;
    index: u64 = 0;
    while index < text.length {
        codepoint, byte_length := decode_utf8(text, index);
        index += byte_length;
        if !is_combining_mark(codepoint) count++;
    }
    return count;
}

u32 utf8_char_count(BufferLine* line) {
    if line == null || line.length == 0 return 0;

    count: u32 = 0;
    index: u64 = 0;
    line_cursor := init_line_char_cursor(line);
    while index < line.length {
        codepoint, byte_length := decode_utf8(&line_cursor, line, index);
        index += byte_length;
        if !is_combining_mark(codepoint) count++;
    }
    return count;
}

u32 utf8_column_at_byte(string text, u32 byte_offset) {
    limit := byte_offset;
    if limit > text.length limit = cast(u32, text.length);

    column: u32 = 0;
    index: u64 = 0;
    while index < limit {
        codepoint, byte_length := decode_utf8(text, index);
        index += byte_length;
        if !is_combining_mark(codepoint) column++;
    }
    return column;
}

u32 utf8_column_at_byte(BufferLine* line, u32 byte_offset) {
    if line == null || line.length == 0 return 0;

    limit := byte_offset;
    if limit > line.length limit = cast(u32, line.length);

    column: u32 = 0;
    index: u64 = 0;
    line_cursor := init_line_char_cursor(line);
    while index < limit {
        codepoint, byte_length := decode_utf8(&line_cursor, line, index);
        index += byte_length;
        if !is_combining_mark(codepoint) column++;
    }
    return column;
}

u32 utf8_byte_at_column(string text, u32 target_column) {
    column: u32 = 0;
    index: u64 = 0;
    while index < text.length && column < target_column {
        codepoint, byte_length := decode_utf8(text, index);
        index += byte_length;
        if !is_combining_mark(codepoint) column++;
    }
    while index < text.length {
        codepoint, byte_length := decode_utf8(text, index);
        if !is_combining_mark(codepoint) break;
        index += byte_length;
    }
    return cast(u32, index);
}

u32 utf8_byte_at_column(BufferLine* line, u32 target_column) {
    if line == null || line.length == 0 return 0;

    column: u32 = 0;
    index: u64 = 0;
    line_cursor := init_line_char_cursor(line);
    while index < line.length && column < target_column {
        codepoint, byte_length := decode_utf8(&line_cursor, line, index);
        index += byte_length;
        if !is_combining_mark(codepoint) column++;
    }
    while index < line.length {
        codepoint, byte_length := decode_utf8(&line_cursor, line, index);
        if !is_combining_mark(codepoint) break;
        index += byte_length;
    }
    return cast(u32, index);
}

u32 utf8_truncate_byte_length(string text, u32 max_chars) {
    return utf8_byte_at_column(text, max_chars);
}
