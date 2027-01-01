Syntax* get_syntax_for_file(string file_path) {
    extension_start := file_path.length;
    each i in file_path.length {
        if file_path[i] == '.' {
            extension_start = i + 1;
        }
    }

    result: Syntax*;
    if extension_start < file_path.length {
        extension: string = {
            length = file_path.length - extension_start;
            data = file_path.data + extension_start;
        }

        result = get_syntax_for_extension(extension);
    }

    return result;
}

Syntax* get_syntax_for_extension(string extension) {
    trim_whitespace_from_end(&extension);

    target: Syntax = { extension = extension; }
    syntax_index := binary_search(syntax_configurations, target, compare_syntax_by_extension);
    if syntax_index >= 0 {
        return &syntax_configurations[syntax_index];
    }

    return null;
}


struct Syntax {
    extension: string;
    line_color_modifiers: Array<LineColorModifier>;
    keywords: Array<SyntaxKeyword>;
    max_keyword_length: u32;
    single_line_comment: string;
    multi_line_comment_start: string;
    multi_line_comment_end: string;
    char_boundary: u8;
    string_boundary: u8;
    multi_line_string_boundary: string;
}

struct LineColorModifier {
    start: string;
    color: SyntaxColor;
}

struct SyntaxKeyword {
    value: string;
    color: SyntaxColor;
}

enum SyntaxColor : u8 {
    Red;
    Green;
    Yellow;
    Blue;
    Purple;
    Aqua;
    Orange;
}

syntax_colors := 7; #const

int compare_syntax_by_extension(Syntax a, Syntax b) {
    return string_compare(a.extension, b.extension);
}

#run {
    if syntax_configurations.length > 1 {
        each i in 1..syntax_configurations.length - 1 {
            previous := syntax_configurations[i - 1].extension;
            current := syntax_configurations[i].extension;
            if string_compare(previous, current) >= 0 {
                error_message := temp_string("Syntax configurations are not sorted: '", previous, "' before '", current, "'");
                report_error(error_message);
            }
        }
    }

    each syntax in syntax_configurations {
        if syntax.keywords.length > 1 {
            each i in 1..syntax.keywords.length - 1 {
                previous := syntax.keywords[i - 1].value;
                current := syntax.keywords[i].value;
                if string_compare(previous, current) >= 0 {
                    error_message := temp_string("Syntax keywords for '", syntax.extension, "' are not sorted: '", previous, "' before '", current, "'");
                    report_error(error_message);
                }
            }
        }
    }
}

#private

syntax_configurations: Array<Syntax> = [
    {
        extension = "c";
        keywords = [
            { value = "auto";     color = SyntaxColor.Orange; },
            { value = "break";    color = SyntaxColor.Red; },
            { value = "case";     color = SyntaxColor.Red; },
            { value = "char";     color = SyntaxColor.Yellow; },
            { value = "const";    color = SyntaxColor.Orange; },
            { value = "continue"; color = SyntaxColor.Red; },
            { value = "default";  color = SyntaxColor.Red; },
            { value = "do";       color = SyntaxColor.Red; },
            { value = "double";   color = SyntaxColor.Yellow; },
            { value = "else";     color = SyntaxColor.Red; },
            { value = "enum";     color = SyntaxColor.Aqua; },
            { value = "extern";   color = SyntaxColor.Orange; },
            { value = "false";    color = SyntaxColor.Purple; },
            { value = "float";    color = SyntaxColor.Yellow; },
            { value = "for";      color = SyntaxColor.Red; },
            { value = "goto";     color = SyntaxColor.Red; },
            { value = "if";       color = SyntaxColor.Red; },
            { value = "int";      color = SyntaxColor.Yellow; },
            { value = "long";     color = SyntaxColor.Yellow; },
            { value = "register"; color = SyntaxColor.Orange; },
            { value = "return";   color = SyntaxColor.Red; },
            { value = "short";    color = SyntaxColor.Yellow; },
            { value = "signed";   color = SyntaxColor.Yellow; },
            { value = "sizeof";   color = SyntaxColor.Purple; },
            { value = "static";   color = SyntaxColor.Red; },
            { value = "struct";   color = SyntaxColor.Aqua; },
            { value = "switch";   color = SyntaxColor.Red; },
            { value = "true";     color = SyntaxColor.Purple; },
            { value = "typedef";  color = SyntaxColor.Aqua; },
            { value = "union";    color = SyntaxColor.Aqua; },
            { value = "unsigned"; color = SyntaxColor.Yellow; },
            { value = "void";     color = SyntaxColor.Yellow; },
            { value = "volatile"; color = SyntaxColor.Orange; },
            { value = "while";    color = SyntaxColor.Red; },
        ]
        max_keyword_length = 8;
        single_line_comment = "//";
        multi_line_comment_start = "/*";
        multi_line_comment_end = "*/";
        char_boundary = '\'';
        string_boundary = '\"';
    },
    {
        extension = "cpp";
        keywords = [
            { value = "__cplusplus";      color = SyntaxColor.Purple; },
            { value = "auto";             color = SyntaxColor.Orange; },
            { value = "bool";             color = SyntaxColor.Yellow; },
            { value = "break";            color = SyntaxColor.Red; },
            { value = "case";             color = SyntaxColor.Red; },
            { value = "catch";            color = SyntaxColor.Red; },
            { value = "char";             color = SyntaxColor.Yellow; },
            { value = "class";            color = SyntaxColor.Aqua; },
            { value = "const";            color = SyntaxColor.Orange; },
            { value = "const_cast";       color = SyntaxColor.Red; },
            { value = "constexpr";        color = SyntaxColor.Orange; },
            { value = "continue";         color = SyntaxColor.Red; },
            { value = "decltype";         color = SyntaxColor.Orange; },
            { value = "default";          color = SyntaxColor.Red; },
            { value = "delete";           color = SyntaxColor.Red; },
            { value = "do";               color = SyntaxColor.Red; },
            { value = "double";           color = SyntaxColor.Yellow; },
            { value = "dynamic_cast";     color = SyntaxColor.Red; },
            { value = "else";             color = SyntaxColor.Red; },
            { value = "enum";             color = SyntaxColor.Aqua; },
            { value = "explicit";         color = SyntaxColor.Yellow; },
            { value = "export";           color = SyntaxColor.Yellow; },
            { value = "extern";           color = SyntaxColor.Orange; },
            { value = "false";            color = SyntaxColor.Purple; },
            { value = "final";            color = SyntaxColor.Yellow; },
            { value = "float";            color = SyntaxColor.Yellow; },
            { value = "for";              color = SyntaxColor.Red; },
            { value = "friend";           color = SyntaxColor.Red; },
            { value = "goto";             color = SyntaxColor.Red; },
            { value = "if";               color = SyntaxColor.Red; },
            { value = "inline";           color = SyntaxColor.Yellow; },
            { value = "int";              color = SyntaxColor.Yellow; },
            { value = "long";             color = SyntaxColor.Yellow; },
            { value = "mutable";          color = SyntaxColor.Orange; },
            { value = "namespace";        color = SyntaxColor.Aqua; },
            { value = "new";              color = SyntaxColor.Red; },
            { value = "noexcept";         color = SyntaxColor.Red; },
            { value = "nullptr";          color = SyntaxColor.Purple; },
            { value = "nullptr_t";        color = SyntaxColor.Yellow; },
            { value = "override";         color = SyntaxColor.Yellow; },
            { value = "private";          color = SyntaxColor.Red; },
            { value = "protected";        color = SyntaxColor.Red; },
            { value = "public";           color = SyntaxColor.Red; },
            { value = "register";         color = SyntaxColor.Orange; },
            { value = "reinterpret_cast"; color = SyntaxColor.Red; },
            { value = "return";           color = SyntaxColor.Red; },
            { value = "short";            color = SyntaxColor.Yellow; },
            { value = "signed";           color = SyntaxColor.Yellow; },
            { value = "sizeof";           color = SyntaxColor.Purple; },
            { value = "static";           color = SyntaxColor.Red; },
            { value = "static_cast";      color = SyntaxColor.Red; },
            { value = "struct";           color = SyntaxColor.Aqua; },
            { value = "switch";           color = SyntaxColor.Red; },
            { value = "template";         color = SyntaxColor.Aqua; },
            { value = "this";             color = SyntaxColor.Red; },
            { value = "thread_local";     color = SyntaxColor.Orange; },
            { value = "throw";            color = SyntaxColor.Red; },
            { value = "true";             color = SyntaxColor.Purple; },
            { value = "try";              color = SyntaxColor.Red; },
            { value = "typedef";          color = SyntaxColor.Aqua; },
            { value = "typename";         color = SyntaxColor.Aqua; },
            { value = "union";            color = SyntaxColor.Aqua; },
            { value = "unsigned";         color = SyntaxColor.Yellow; },
            { value = "using";            color = SyntaxColor.Red; },
            { value = "virtual";          color = SyntaxColor.Yellow; },
            { value = "void";             color = SyntaxColor.Yellow; },
            { value = "volatile";         color = SyntaxColor.Orange; },
            { value = "wchar_t";          color = SyntaxColor.Yellow; },
            { value = "while";            color = SyntaxColor.Red; },
        ]
        max_keyword_length = 16;
        single_line_comment = "//";
        multi_line_comment_start = "/*";
        multi_line_comment_end = "*/";
        char_boundary = '\'';
        string_boundary = '\"';
    },
    {
        extension = "cs";
        keywords = [
            { value = "abstract";   color = SyntaxColor.Orange; },
            { value = "as";         color = SyntaxColor.Red; },
            { value = "base";       color = SyntaxColor.Red; },
            { value = "bool";       color = SyntaxColor.Yellow; },
            { value = "break";      color = SyntaxColor.Red; },
            { value = "byte";       color = SyntaxColor.Yellow; },
            { value = "case";       color = SyntaxColor.Red; },
            { value = "catch";      color = SyntaxColor.Red; },
            { value = "char";       color = SyntaxColor.Yellow; },
            { value = "checked";    color = SyntaxColor.Orange; },
            { value = "class";      color = SyntaxColor.Aqua; },
            { value = "const";      color = SyntaxColor.Orange; },
            { value = "continue";   color = SyntaxColor.Red; },
            { value = "decimal";    color = SyntaxColor.Yellow; },
            { value = "default";    color = SyntaxColor.Red; },
            { value = "delegate";   color = SyntaxColor.Orange; },
            { value = "do";         color = SyntaxColor.Red; },
            { value = "double";     color = SyntaxColor.Yellow; },
            { value = "else";       color = SyntaxColor.Red; },
            { value = "enum";       color = SyntaxColor.Aqua; },
            { value = "event";      color = SyntaxColor.Orange; },
            { value = "explicit";   color = SyntaxColor.Red; },
            { value = "extern";     color = SyntaxColor.Orange; },
            { value = "false";      color = SyntaxColor.Purple; },
            { value = "finally";    color = SyntaxColor.Red; },
            { value = "fixed";      color = SyntaxColor.Red; },
            { value = "float";      color = SyntaxColor.Yellow; },
            { value = "for";        color = SyntaxColor.Red; },
            { value = "foreach";    color = SyntaxColor.Red; },
            { value = "goto";       color = SyntaxColor.Red; },
            { value = "if";         color = SyntaxColor.Red; },
            { value = "implicit";   color = SyntaxColor.Red; },
            { value = "in";         color = SyntaxColor.Red; },
            { value = "int";        color = SyntaxColor.Yellow; },
            { value = "interface";  color = SyntaxColor.Aqua; },
            { value = "internal";   color = SyntaxColor.Orange; },
            { value = "is";         color = SyntaxColor.Red; },
            { value = "lock";       color = SyntaxColor.Red; },
            { value = "long";       color = SyntaxColor.Yellow; },
            { value = "namespace";  color = SyntaxColor.Aqua; },
            { value = "new";        color = SyntaxColor.Red; },
            { value = "null";       color = SyntaxColor.Purple; },
            { value = "object";     color = SyntaxColor.Yellow; },
            { value = "operator";   color = SyntaxColor.Orange; },
            { value = "out";        color = SyntaxColor.Red; },
            { value = "override";   color = SyntaxColor.Orange; },
            { value = "params";     color = SyntaxColor.Red; },
            { value = "private";    color = SyntaxColor.Orange; },
            { value = "protected";  color = SyntaxColor.Orange; },
            { value = "public";     color = SyntaxColor.Orange; },
            { value = "readonly";   color = SyntaxColor.Orange; },
            { value = "ref";        color = SyntaxColor.Red; },
            { value = "return";     color = SyntaxColor.Red; },
            { value = "sbyte";      color = SyntaxColor.Yellow; },
            { value = "sealed";     color = SyntaxColor.Orange; },
            { value = "short";      color = SyntaxColor.Yellow; },
            { value = "sizeof";     color = SyntaxColor.Red; },
            { value = "stackalloc"; color = SyntaxColor.Red; },
            { value = "static";     color = SyntaxColor.Orange; },
            { value = "string";     color = SyntaxColor.Yellow; },
            { value = "struct";     color = SyntaxColor.Aqua; },
            { value = "switch";     color = SyntaxColor.Red; },
            { value = "this";       color = SyntaxColor.Red; },
            { value = "throw";      color = SyntaxColor.Red; },
            { value = "true";       color = SyntaxColor.Purple; },
            { value = "try";        color = SyntaxColor.Red; },
            { value = "typeof";     color = SyntaxColor.Red; },
            { value = "uint";       color = SyntaxColor.Yellow; },
            { value = "ulong";      color = SyntaxColor.Yellow; },
            { value = "unchecked";  color = SyntaxColor.Red; },
            { value = "unsafe";     color = SyntaxColor.Orange; },
            { value = "ushort";     color = SyntaxColor.Yellow; },
            { value = "using";      color = SyntaxColor.Red; },
            { value = "virtual";    color = SyntaxColor.Orange; },
            { value = "void";       color = SyntaxColor.Yellow; },
            { value = "volatile";   color = SyntaxColor.Orange; },
            { value = "while";      color = SyntaxColor.Red; },
        ]
        max_keyword_length = 10;
        single_line_comment = "//";
        multi_line_comment_start = "/*";
        multi_line_comment_end = "*/";
        char_boundary = '\'';
        string_boundary = '\"';
    },
    {
        extension = "diff";
        line_color_modifiers = [
            { start = "<";     color = SyntaxColor.Red; },
            { start = "-";     color = SyntaxColor.Red; },
            { start = ">";     color = SyntaxColor.Green; },
            { start = "+";     color = SyntaxColor.Green; },
            { start = "+++";   color = SyntaxColor.Yellow; },
            { start = "==== "; color = SyntaxColor.Orange; },
            { start = "diff "; color = SyntaxColor.Orange; },
            { start = "index"; color = SyntaxColor.Aqua; },
            { start = "---";   color = SyntaxColor.Blue; },
            { start = "--- ";  color = SyntaxColor.Orange; },
            { start = "@@";    color = SyntaxColor.Blue; },
        ]
    },
    {
        extension = "h";
        keywords = [
            { value = "auto";     color = SyntaxColor.Orange; },
            { value = "break";    color = SyntaxColor.Red; },
            { value = "case";     color = SyntaxColor.Red; },
            { value = "char";     color = SyntaxColor.Yellow; },
            { value = "const";    color = SyntaxColor.Orange; },
            { value = "continue"; color = SyntaxColor.Red; },
            { value = "default";  color = SyntaxColor.Red; },
            { value = "do";       color = SyntaxColor.Red; },
            { value = "double";   color = SyntaxColor.Yellow; },
            { value = "else";     color = SyntaxColor.Red; },
            { value = "enum";     color = SyntaxColor.Aqua; },
            { value = "extern";   color = SyntaxColor.Orange; },
            { value = "false";    color = SyntaxColor.Purple; },
            { value = "float";    color = SyntaxColor.Yellow; },
            { value = "for";      color = SyntaxColor.Red; },
            { value = "goto";     color = SyntaxColor.Red; },
            { value = "if";       color = SyntaxColor.Red; },
            { value = "int";      color = SyntaxColor.Yellow; },
            { value = "long";     color = SyntaxColor.Yellow; },
            { value = "register"; color = SyntaxColor.Orange; },
            { value = "return";   color = SyntaxColor.Red; },
            { value = "short";    color = SyntaxColor.Yellow; },
            { value = "signed";   color = SyntaxColor.Yellow; },
            { value = "sizeof";   color = SyntaxColor.Purple; },
            { value = "static";   color = SyntaxColor.Red; },
            { value = "struct";   color = SyntaxColor.Aqua; },
            { value = "switch";   color = SyntaxColor.Red; },
            { value = "true";     color = SyntaxColor.Purple; },
            { value = "typedef";  color = SyntaxColor.Aqua; },
            { value = "union";    color = SyntaxColor.Aqua; },
            { value = "unsigned"; color = SyntaxColor.Yellow; },
            { value = "void";     color = SyntaxColor.Yellow; },
            { value = "volatile"; color = SyntaxColor.Orange; },
            { value = "while";    color = SyntaxColor.Red; },
        ]
        max_keyword_length = 8;
        single_line_comment = "//";
        multi_line_comment_start = "/*";
        multi_line_comment_end = "*/";
        char_boundary = '\'';
        string_boundary = '\"';
    },
    {
        extension = "lua";
        keywords = [
            { value = "and";      color = SyntaxColor.Red; },
            { value = "break";    color = SyntaxColor.Red; },
            { value = "do";       color = SyntaxColor.Red; },
            { value = "else";     color = SyntaxColor.Red; },
            { value = "elseif";   color = SyntaxColor.Red; },
            { value = "end";      color = SyntaxColor.Red; },
            { value = "false";    color = SyntaxColor.Purple; },
            { value = "for";      color = SyntaxColor.Red; },
            { value = "function"; color = SyntaxColor.Red; },
            { value = "goto";     color = SyntaxColor.Red; },
            { value = "if";       color = SyntaxColor.Red; },
            { value = "in";       color = SyntaxColor.Red; },
            { value = "local";    color = SyntaxColor.Red; },
            { value = "nil";      color = SyntaxColor.Orange; },
            { value = "not";      color = SyntaxColor.Red; },
            { value = "or";       color = SyntaxColor.Red; },
            { value = "repeat";   color = SyntaxColor.Red; },
            { value = "return";   color = SyntaxColor.Red; },
            { value = "self";     color = SyntaxColor.Orange; },
            { value = "then";     color = SyntaxColor.Red; },
            { value = "true";     color = SyntaxColor.Purple; },
            { value = "until";    color = SyntaxColor.Red; },
            { value = "while";    color = SyntaxColor.Red; },
        ]
        max_keyword_length = 8;
        single_line_comment = "--";
        multi_line_comment_start = "--[[";
        multi_line_comment_end = "]]";
        char_boundary = '\'';
        string_boundary = '\"';
    },
    {
        extension = "ol";
        keywords = [
            { value = "Any";       color = SyntaxColor.Yellow; },
            { value = "Array";     color = SyntaxColor.Yellow; },
            { value = "CArray";    color = SyntaxColor.Yellow; },
            { value = "Params";    color = SyntaxColor.Orange; },
            { value = "Type";      color = SyntaxColor.Yellow; },
            { value = "asm";       color = SyntaxColor.Orange; },
            { value = "bool";      color = SyntaxColor.Yellow; },
            { value = "break";     color = SyntaxColor.Red; },
            { value = "case";      color = SyntaxColor.Red; },
            { value = "cast";      color = SyntaxColor.Orange; },
            { value = "continue";  color = SyntaxColor.Red; },
            { value = "default";   color = SyntaxColor.Red; },
            { value = "defer";     color = SyntaxColor.Orange; },
            { value = "each";      color = SyntaxColor.Red; },
            { value = "else";      color = SyntaxColor.Red; },
            { value = "enum";      color = SyntaxColor.Aqua; },
            { value = "false";     color = SyntaxColor.Purple; },
            { value = "float";     color = SyntaxColor.Yellow; },
            { value = "float64";   color = SyntaxColor.Yellow; },
            { value = "if";        color = SyntaxColor.Red; },
            { value = "in";        color = SyntaxColor.Orange; },
            { value = "int";       color = SyntaxColor.Yellow; },
            { value = "interface"; color = SyntaxColor.Aqua; },
            { value = "null";      color = SyntaxColor.Purple; },
            { value = "operator";  color = SyntaxColor.Orange; },
            { value = "out";       color = SyntaxColor.Orange; },
            { value = "return";    color = SyntaxColor.Red; },
            { value = "s16";       color = SyntaxColor.Yellow; },
            { value = "s32";       color = SyntaxColor.Yellow; },
            { value = "s64";       color = SyntaxColor.Yellow; },
            { value = "s8";        color = SyntaxColor.Yellow; },
            { value = "string";    color = SyntaxColor.Yellow; },
            { value = "struct";    color = SyntaxColor.Aqua; },
            { value = "switch";    color = SyntaxColor.Red; },
            { value = "true";      color = SyntaxColor.Purple; },
            { value = "u16";       color = SyntaxColor.Yellow; },
            { value = "u32";       color = SyntaxColor.Yellow; },
            { value = "u64";       color = SyntaxColor.Yellow; },
            { value = "u8";        color = SyntaxColor.Yellow; },
            { value = "union";     color = SyntaxColor.Aqua; },
            { value = "void";      color = SyntaxColor.Yellow; },
            { value = "while";     color = SyntaxColor.Red; },
        ]
        max_keyword_length = 9;
        single_line_comment = "//";
        multi_line_comment_start = "/*";
        multi_line_comment_end = "*/";
        char_boundary = '\'';
        string_boundary = '\"';
        multi_line_string_boundary = "\"\"\"";
    },
]
