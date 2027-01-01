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

    target: SyntaxExtensionMapping = { extension = extension; }
    mapping_index := binary_search(syntax_extension_mappings, target, compare_syntax_mapping_by_extension);
    if mapping_index >= 0 {
        language_index := cast(int, syntax_extension_mappings[mapping_index].language);
        return &syntax_configurations[language_index];
    }

    return null;
}


struct Syntax {
    name: string;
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

#run {
    if syntax_extension_mappings.length > 1 {
        each i in 1..syntax_extension_mappings.length - 1 {
            previous := syntax_extension_mappings[i - 1].extension;
            current := syntax_extension_mappings[i].extension;
            if string_compare(previous, current) >= 0 {
                error_message := temp_string("Syntax extension mappings are not sorted: '", previous, "' before '", current, "'");
                report_error(error_message);
            }
        }
    }

    each mapping in syntax_extension_mappings {
        language_index := cast(int, mapping.language);
        if language_index < 0 || language_index >= syntax_configurations.length {
            error_message := temp_string("Syntax extension mapping for '", mapping.extension, "' has an invalid language index");
            report_error(error_message);
        }
    }

    each syntax in syntax_configurations {
        longest_keyword_length: u32 = 0;
        each keyword, keyword_index in syntax.keywords {
            if keyword.value.length > longest_keyword_length {
                longest_keyword_length = cast(u32, keyword.value.length);
            }

            each char_index in keyword.value.length {
                char := keyword.value[char_index];
                is_digit := char >= '0' && char <= '9';
                is_upper := char >= 'A' && char <= 'Z';
                is_lower := char >= 'a' && char <= 'z';
                if !is_digit && !is_upper && !is_lower && char != '_' {
                    error_message := temp_string("Syntax keyword '", keyword.value, "' for '", syntax.name, "' contains non-identifier character");
                    report_error(error_message);
                }
            }

            if keyword_index > 0 {
                previous := syntax.keywords[keyword_index - 1].value;
                current := keyword.value;
                if string_compare(previous, current) >= 0 {
                    error_message := temp_string("Syntax keywords for '", syntax.name, "' are not sorted: '", previous, "' before '", current, "'");
                    report_error(error_message);
                }
            }
        }

        if syntax.max_keyword_length != longest_keyword_length {
            error_message := temp_string("Syntax max_keyword_length for '", syntax.name, "' does not match longest keyword length");
            report_error(error_message);
        }
    }
}

#private

enum SyntaxLanguage : int {
    C;
    Cpp;
    CSharp;
    Css;
    Diff;
    Glsl;
    Go;
    Html;
    Java;
    JavaScript;
    Json;
    Kotlin;
    Lua;
    Markdown;
    Ol;
    Php;
    Python;
    Ruby;
    Rust;
    Shell;
    Sql;
    Swift;
    Toml;
    TypeScript;
    Yaml;
    Zig;
}

struct SyntaxExtensionMapping {
    extension: string;
    language: SyntaxLanguage;
}

int compare_syntax_mapping_by_extension(SyntaxExtensionMapping a, SyntaxExtensionMapping b) {
    return string_compare(a.extension, b.extension);
}

syntax_extension_mappings: Array<SyntaxExtensionMapping> = [
    { extension = "bash";     language = SyntaxLanguage.Shell; },
    { extension = "c";        language = SyntaxLanguage.C; },
    { extension = "cc";       language = SyntaxLanguage.Cpp; },
    { extension = "cjs";      language = SyntaxLanguage.JavaScript; },
    { extension = "comp";     language = SyntaxLanguage.Glsl; },
    { extension = "cpp";      language = SyntaxLanguage.Cpp; },
    { extension = "cs";       language = SyntaxLanguage.CSharp; },
    { extension = "css";      language = SyntaxLanguage.Css; },
    { extension = "cts";      language = SyntaxLanguage.TypeScript; },
    { extension = "cxx";      language = SyntaxLanguage.Cpp; },
    { extension = "diff";     language = SyntaxLanguage.Diff; },
    { extension = "frag";     language = SyntaxLanguage.Glsl; },
    { extension = "geom";     language = SyntaxLanguage.Glsl; },
    { extension = "glsl";     language = SyntaxLanguage.Glsl; },
    { extension = "go";       language = SyntaxLanguage.Go; },
    { extension = "h";        language = SyntaxLanguage.C; },
    { extension = "hh";       language = SyntaxLanguage.Cpp; },
    { extension = "hlsl";     language = SyntaxLanguage.Glsl; },
    { extension = "hpp";      language = SyntaxLanguage.Cpp; },
    { extension = "htm";      language = SyntaxLanguage.Html; },
    { extension = "html";     language = SyntaxLanguage.Html; },
    { extension = "hxx";      language = SyntaxLanguage.Cpp; },
    { extension = "java";     language = SyntaxLanguage.Java; },
    { extension = "js";       language = SyntaxLanguage.JavaScript; },
    { extension = "json";     language = SyntaxLanguage.Json; },
    { extension = "jsonc";    language = SyntaxLanguage.Json; },
    { extension = "jsx";      language = SyntaxLanguage.JavaScript; },
    { extension = "kt";       language = SyntaxLanguage.Kotlin; },
    { extension = "kts";      language = SyntaxLanguage.Kotlin; },
    { extension = "less";     language = SyntaxLanguage.Css; },
    { extension = "lua";      language = SyntaxLanguage.Lua; },
    { extension = "markdown"; language = SyntaxLanguage.Markdown; },
    { extension = "md";       language = SyntaxLanguage.Markdown; },
    { extension = "mjs";      language = SyntaxLanguage.JavaScript; },
    { extension = "mts";      language = SyntaxLanguage.TypeScript; },
    { extension = "ol";       language = SyntaxLanguage.Ol; },
    { extension = "patch";    language = SyntaxLanguage.Diff; },
    { extension = "php";      language = SyntaxLanguage.Php; },
    { extension = "py";       language = SyntaxLanguage.Python; },
    { extension = "pyi";      language = SyntaxLanguage.Python; },
    { extension = "pyw";      language = SyntaxLanguage.Python; },
    { extension = "rb";       language = SyntaxLanguage.Ruby; },
    { extension = "rs";       language = SyntaxLanguage.Rust; },
    { extension = "scss";     language = SyntaxLanguage.Css; },
    { extension = "sh";       language = SyntaxLanguage.Shell; },
    { extension = "sql";      language = SyntaxLanguage.Sql; },
    { extension = "svg";      language = SyntaxLanguage.Html; },
    { extension = "swift";    language = SyntaxLanguage.Swift; },
    { extension = "tesc";     language = SyntaxLanguage.Glsl; },
    { extension = "tese";     language = SyntaxLanguage.Glsl; },
    { extension = "toml";     language = SyntaxLanguage.Toml; },
    { extension = "ts";       language = SyntaxLanguage.TypeScript; },
    { extension = "tsx";      language = SyntaxLanguage.TypeScript; },
    { extension = "vert";     language = SyntaxLanguage.Glsl; },
    { extension = "xml";      language = SyntaxLanguage.Html; },
    { extension = "yaml";     language = SyntaxLanguage.Yaml; },
    { extension = "yml";      language = SyntaxLanguage.Yaml; },
    { extension = "zig";      language = SyntaxLanguage.Zig; },
    { extension = "zsh";      language = SyntaxLanguage.Shell; },
]

syntax_configurations: Array<Syntax> = [
    {
        name = "C";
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
        name = "C++";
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
        name = "C#";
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
        name = "CSS";
        keywords = [
            { value = "absolute";    color = SyntaxColor.Purple; },
            { value = "auto";        color = SyntaxColor.Purple; },
            { value = "block";       color = SyntaxColor.Purple; },
            { value = "bold";        color = SyntaxColor.Purple; },
            { value = "center";      color = SyntaxColor.Purple; },
            { value = "column";      color = SyntaxColor.Purple; },
            { value = "fixed";       color = SyntaxColor.Purple; },
            { value = "flex";        color = SyntaxColor.Purple; },
            { value = "grid";        color = SyntaxColor.Purple; },
            { value = "hidden";      color = SyntaxColor.Purple; },
            { value = "important";   color = SyntaxColor.Red; },
            { value = "inherit";     color = SyntaxColor.Orange; },
            { value = "initial";     color = SyntaxColor.Orange; },
            { value = "inline";      color = SyntaxColor.Purple; },
            { value = "italic";      color = SyntaxColor.Purple; },
            { value = "left";        color = SyntaxColor.Purple; },
            { value = "none";        color = SyntaxColor.Purple; },
            { value = "normal";      color = SyntaxColor.Purple; },
            { value = "relative";    color = SyntaxColor.Purple; },
            { value = "right";       color = SyntaxColor.Purple; },
            { value = "row";         color = SyntaxColor.Purple; },
            { value = "solid";       color = SyntaxColor.Purple; },
            { value = "static";      color = SyntaxColor.Purple; },
            { value = "sticky";      color = SyntaxColor.Purple; },
            { value = "transparent"; color = SyntaxColor.Purple; },
            { value = "unset";       color = SyntaxColor.Orange; },
            { value = "visible";     color = SyntaxColor.Purple; },
        ]
        max_keyword_length = 11;
        single_line_comment = "//";
        multi_line_comment_start = "/*";
        multi_line_comment_end = "*/";
        char_boundary = '\'';
        string_boundary = '\"';
    },
    {
        name = "Diff";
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
        name = "GLSL";
        keywords = [
            { value = "bool";          color = SyntaxColor.Yellow; },
            { value = "break";         color = SyntaxColor.Red; },
            { value = "bvec2";         color = SyntaxColor.Yellow; },
            { value = "bvec3";         color = SyntaxColor.Yellow; },
            { value = "bvec4";         color = SyntaxColor.Yellow; },
            { value = "case";          color = SyntaxColor.Red; },
            { value = "centroid";      color = SyntaxColor.Orange; },
            { value = "const";         color = SyntaxColor.Orange; },
            { value = "continue";      color = SyntaxColor.Red; },
            { value = "default";       color = SyntaxColor.Red; },
            { value = "discard";       color = SyntaxColor.Red; },
            { value = "dmat2";         color = SyntaxColor.Yellow; },
            { value = "dmat3";         color = SyntaxColor.Yellow; },
            { value = "dmat4";         color = SyntaxColor.Yellow; },
            { value = "do";            color = SyntaxColor.Red; },
            { value = "double";        color = SyntaxColor.Yellow; },
            { value = "dvec2";         color = SyntaxColor.Yellow; },
            { value = "dvec3";         color = SyntaxColor.Yellow; },
            { value = "dvec4";         color = SyntaxColor.Yellow; },
            { value = "else";          color = SyntaxColor.Red; },
            { value = "false";         color = SyntaxColor.Purple; },
            { value = "flat";          color = SyntaxColor.Orange; },
            { value = "float";         color = SyntaxColor.Yellow; },
            { value = "for";           color = SyntaxColor.Red; },
            { value = "highp";         color = SyntaxColor.Orange; },
            { value = "if";            color = SyntaxColor.Red; },
            { value = "in";            color = SyntaxColor.Orange; },
            { value = "inout";         color = SyntaxColor.Orange; },
            { value = "int";           color = SyntaxColor.Yellow; },
            { value = "invariant";     color = SyntaxColor.Orange; },
            { value = "isampler2D";    color = SyntaxColor.Yellow; },
            { value = "ivec2";         color = SyntaxColor.Yellow; },
            { value = "ivec3";         color = SyntaxColor.Yellow; },
            { value = "ivec4";         color = SyntaxColor.Yellow; },
            { value = "layout";        color = SyntaxColor.Aqua; },
            { value = "lowp";          color = SyntaxColor.Orange; },
            { value = "mat2";          color = SyntaxColor.Yellow; },
            { value = "mat3";          color = SyntaxColor.Yellow; },
            { value = "mat4";          color = SyntaxColor.Yellow; },
            { value = "mediump";       color = SyntaxColor.Orange; },
            { value = "noperspective"; color = SyntaxColor.Orange; },
            { value = "out";           color = SyntaxColor.Orange; },
            { value = "patch";         color = SyntaxColor.Orange; },
            { value = "precision";     color = SyntaxColor.Orange; },
            { value = "readonly";      color = SyntaxColor.Orange; },
            { value = "return";        color = SyntaxColor.Red; },
            { value = "sample";        color = SyntaxColor.Orange; },
            { value = "sampler1D";     color = SyntaxColor.Yellow; },
            { value = "sampler2D";     color = SyntaxColor.Yellow; },
            { value = "sampler3D";     color = SyntaxColor.Yellow; },
            { value = "samplerCube";   color = SyntaxColor.Yellow; },
            { value = "shared";        color = SyntaxColor.Orange; },
            { value = "smooth";        color = SyntaxColor.Orange; },
            { value = "struct";        color = SyntaxColor.Aqua; },
            { value = "subroutine";    color = SyntaxColor.Aqua; },
            { value = "switch";        color = SyntaxColor.Red; },
            { value = "true";          color = SyntaxColor.Purple; },
            { value = "uint";          color = SyntaxColor.Yellow; },
            { value = "uniform";       color = SyntaxColor.Orange; },
            { value = "usampler2D";    color = SyntaxColor.Yellow; },
            { value = "uvec2";         color = SyntaxColor.Yellow; },
            { value = "uvec3";         color = SyntaxColor.Yellow; },
            { value = "uvec4";         color = SyntaxColor.Yellow; },
            { value = "varying";       color = SyntaxColor.Orange; },
            { value = "vec2";          color = SyntaxColor.Yellow; },
            { value = "vec3";          color = SyntaxColor.Yellow; },
            { value = "vec4";          color = SyntaxColor.Yellow; },
            { value = "void";          color = SyntaxColor.Yellow; },
            { value = "volatile";      color = SyntaxColor.Orange; },
            { value = "while";         color = SyntaxColor.Red; },
            { value = "writeonly";     color = SyntaxColor.Orange; },
        ]
        max_keyword_length = 13;
        single_line_comment = "//";
        multi_line_comment_start = "/*";
        multi_line_comment_end = "*/";
        string_boundary = '\"';
    },
    {
        name = "Go";
        keywords = [
            { value = "any";         color = SyntaxColor.Yellow; },
            { value = "bool";        color = SyntaxColor.Yellow; },
            { value = "break";       color = SyntaxColor.Red; },
            { value = "byte";        color = SyntaxColor.Yellow; },
            { value = "case";        color = SyntaxColor.Red; },
            { value = "chan";        color = SyntaxColor.Aqua; },
            { value = "comparable";  color = SyntaxColor.Yellow; },
            { value = "complex128";  color = SyntaxColor.Yellow; },
            { value = "complex64";   color = SyntaxColor.Yellow; },
            { value = "const";       color = SyntaxColor.Orange; },
            { value = "continue";    color = SyntaxColor.Red; },
            { value = "default";     color = SyntaxColor.Red; },
            { value = "defer";       color = SyntaxColor.Orange; },
            { value = "else";        color = SyntaxColor.Red; },
            { value = "error";       color = SyntaxColor.Yellow; },
            { value = "fallthrough"; color = SyntaxColor.Red; },
            { value = "false";       color = SyntaxColor.Purple; },
            { value = "float32";     color = SyntaxColor.Yellow; },
            { value = "float64";     color = SyntaxColor.Yellow; },
            { value = "for";         color = SyntaxColor.Red; },
            { value = "func";        color = SyntaxColor.Red; },
            { value = "go";          color = SyntaxColor.Orange; },
            { value = "goto";        color = SyntaxColor.Red; },
            { value = "if";          color = SyntaxColor.Red; },
            { value = "import";      color = SyntaxColor.Red; },
            { value = "int";         color = SyntaxColor.Yellow; },
            { value = "int16";       color = SyntaxColor.Yellow; },
            { value = "int32";       color = SyntaxColor.Yellow; },
            { value = "int64";       color = SyntaxColor.Yellow; },
            { value = "int8";        color = SyntaxColor.Yellow; },
            { value = "interface";   color = SyntaxColor.Aqua; },
            { value = "iota";        color = SyntaxColor.Purple; },
            { value = "map";         color = SyntaxColor.Aqua; },
            { value = "nil";         color = SyntaxColor.Purple; },
            { value = "package";     color = SyntaxColor.Aqua; },
            { value = "range";       color = SyntaxColor.Red; },
            { value = "return";      color = SyntaxColor.Red; },
            { value = "rune";        color = SyntaxColor.Yellow; },
            { value = "select";      color = SyntaxColor.Red; },
            { value = "string";      color = SyntaxColor.Yellow; },
            { value = "struct";      color = SyntaxColor.Aqua; },
            { value = "switch";      color = SyntaxColor.Red; },
            { value = "true";        color = SyntaxColor.Purple; },
            { value = "type";        color = SyntaxColor.Aqua; },
            { value = "uint";        color = SyntaxColor.Yellow; },
            { value = "uint16";      color = SyntaxColor.Yellow; },
            { value = "uint32";      color = SyntaxColor.Yellow; },
            { value = "uint64";      color = SyntaxColor.Yellow; },
            { value = "uint8";       color = SyntaxColor.Yellow; },
            { value = "uintptr";     color = SyntaxColor.Yellow; },
            { value = "var";         color = SyntaxColor.Orange; },
        ]
        max_keyword_length = 11;
        single_line_comment = "//";
        multi_line_comment_start = "/*";
        multi_line_comment_end = "*/";
        char_boundary = '\'';
        string_boundary = '\"';
        multi_line_string_boundary = "`";
    },
    {
        name = "HTML";
        multi_line_comment_start = "<!--";
        multi_line_comment_end = "-->";
        char_boundary = '\'';
        string_boundary = '\"';
    },
    {
        name = "Java";
        keywords = [
            { value = "abstract";     color = SyntaxColor.Orange; },
            { value = "assert";       color = SyntaxColor.Red; },
            { value = "boolean";      color = SyntaxColor.Yellow; },
            { value = "break";        color = SyntaxColor.Red; },
            { value = "byte";         color = SyntaxColor.Yellow; },
            { value = "case";         color = SyntaxColor.Red; },
            { value = "catch";        color = SyntaxColor.Red; },
            { value = "char";         color = SyntaxColor.Yellow; },
            { value = "class";        color = SyntaxColor.Aqua; },
            { value = "continue";     color = SyntaxColor.Red; },
            { value = "default";      color = SyntaxColor.Red; },
            { value = "do";           color = SyntaxColor.Red; },
            { value = "double";       color = SyntaxColor.Yellow; },
            { value = "else";         color = SyntaxColor.Red; },
            { value = "enum";         color = SyntaxColor.Aqua; },
            { value = "extends";      color = SyntaxColor.Aqua; },
            { value = "false";        color = SyntaxColor.Purple; },
            { value = "final";        color = SyntaxColor.Orange; },
            { value = "finally";      color = SyntaxColor.Red; },
            { value = "float";        color = SyntaxColor.Yellow; },
            { value = "for";          color = SyntaxColor.Red; },
            { value = "if";           color = SyntaxColor.Red; },
            { value = "implements";   color = SyntaxColor.Aqua; },
            { value = "import";       color = SyntaxColor.Red; },
            { value = "instanceof";   color = SyntaxColor.Red; },
            { value = "int";          color = SyntaxColor.Yellow; },
            { value = "interface";    color = SyntaxColor.Aqua; },
            { value = "long";         color = SyntaxColor.Yellow; },
            { value = "native";       color = SyntaxColor.Orange; },
            { value = "new";          color = SyntaxColor.Red; },
            { value = "null";         color = SyntaxColor.Purple; },
            { value = "package";      color = SyntaxColor.Aqua; },
            { value = "private";      color = SyntaxColor.Orange; },
            { value = "protected";    color = SyntaxColor.Orange; },
            { value = "public";       color = SyntaxColor.Orange; },
            { value = "record";       color = SyntaxColor.Aqua; },
            { value = "return";       color = SyntaxColor.Red; },
            { value = "sealed";       color = SyntaxColor.Orange; },
            { value = "short";        color = SyntaxColor.Yellow; },
            { value = "static";       color = SyntaxColor.Orange; },
            { value = "strictfp";     color = SyntaxColor.Orange; },
            { value = "super";        color = SyntaxColor.Red; },
            { value = "switch";       color = SyntaxColor.Red; },
            { value = "synchronized"; color = SyntaxColor.Orange; },
            { value = "this";         color = SyntaxColor.Red; },
            { value = "throw";        color = SyntaxColor.Red; },
            { value = "throws";       color = SyntaxColor.Red; },
            { value = "transient";    color = SyntaxColor.Orange; },
            { value = "true";         color = SyntaxColor.Purple; },
            { value = "try";          color = SyntaxColor.Red; },
            { value = "var";          color = SyntaxColor.Orange; },
            { value = "void";         color = SyntaxColor.Yellow; },
            { value = "volatile";     color = SyntaxColor.Orange; },
            { value = "while";        color = SyntaxColor.Red; },
            { value = "yield";        color = SyntaxColor.Red; },
        ]
        max_keyword_length = 12;
        single_line_comment = "//";
        multi_line_comment_start = "/*";
        multi_line_comment_end = "*/";
        char_boundary = '\'';
        string_boundary = '\"';
        multi_line_string_boundary = "\"\"\"";
    },
    {
        name = "JavaScript";
        keywords = [
            { value = "Infinity";   color = SyntaxColor.Purple; },
            { value = "NaN";        color = SyntaxColor.Purple; },
            { value = "async";      color = SyntaxColor.Orange; },
            { value = "await";      color = SyntaxColor.Orange; },
            { value = "break";      color = SyntaxColor.Red; },
            { value = "case";       color = SyntaxColor.Red; },
            { value = "catch";      color = SyntaxColor.Red; },
            { value = "class";      color = SyntaxColor.Aqua; },
            { value = "const";      color = SyntaxColor.Orange; },
            { value = "continue";   color = SyntaxColor.Red; },
            { value = "debugger";   color = SyntaxColor.Orange; },
            { value = "default";    color = SyntaxColor.Red; },
            { value = "delete";     color = SyntaxColor.Red; },
            { value = "do";         color = SyntaxColor.Red; },
            { value = "else";       color = SyntaxColor.Red; },
            { value = "export";     color = SyntaxColor.Red; },
            { value = "extends";    color = SyntaxColor.Aqua; },
            { value = "false";      color = SyntaxColor.Purple; },
            { value = "finally";    color = SyntaxColor.Red; },
            { value = "for";        color = SyntaxColor.Red; },
            { value = "from";       color = SyntaxColor.Red; },
            { value = "function";   color = SyntaxColor.Red; },
            { value = "get";        color = SyntaxColor.Orange; },
            { value = "if";         color = SyntaxColor.Red; },
            { value = "import";     color = SyntaxColor.Red; },
            { value = "in";         color = SyntaxColor.Red; },
            { value = "instanceof"; color = SyntaxColor.Red; },
            { value = "let";        color = SyntaxColor.Orange; },
            { value = "new";        color = SyntaxColor.Red; },
            { value = "null";       color = SyntaxColor.Purple; },
            { value = "of";         color = SyntaxColor.Red; },
            { value = "return";     color = SyntaxColor.Red; },
            { value = "set";        color = SyntaxColor.Orange; },
            { value = "static";     color = SyntaxColor.Orange; },
            { value = "super";      color = SyntaxColor.Red; },
            { value = "switch";     color = SyntaxColor.Red; },
            { value = "this";       color = SyntaxColor.Red; },
            { value = "throw";      color = SyntaxColor.Red; },
            { value = "true";       color = SyntaxColor.Purple; },
            { value = "try";        color = SyntaxColor.Red; },
            { value = "typeof";     color = SyntaxColor.Red; },
            { value = "undefined";  color = SyntaxColor.Purple; },
            { value = "var";        color = SyntaxColor.Orange; },
            { value = "void";       color = SyntaxColor.Yellow; },
            { value = "while";      color = SyntaxColor.Red; },
            { value = "with";       color = SyntaxColor.Red; },
            { value = "yield";      color = SyntaxColor.Red; },
        ]
        max_keyword_length = 10;
        single_line_comment = "//";
        multi_line_comment_start = "/*";
        multi_line_comment_end = "*/";
        char_boundary = '\'';
        string_boundary = '\"';
        multi_line_string_boundary = "`";
    },
    {
        name = "JSON";
        keywords = [
            { value = "false"; color = SyntaxColor.Purple; },
            { value = "null";  color = SyntaxColor.Purple; },
            { value = "true";  color = SyntaxColor.Purple; },
        ]
        max_keyword_length = 5;
        single_line_comment = "//";
        multi_line_comment_start = "/*";
        multi_line_comment_end = "*/";
        string_boundary = '\"';
    },
    {
        name = "Kotlin";
        keywords = [
            { value = "Any";         color = SyntaxColor.Yellow; },
            { value = "Boolean";     color = SyntaxColor.Yellow; },
            { value = "Byte";        color = SyntaxColor.Yellow; },
            { value = "Char";        color = SyntaxColor.Yellow; },
            { value = "Double";      color = SyntaxColor.Yellow; },
            { value = "Float";       color = SyntaxColor.Yellow; },
            { value = "Int";         color = SyntaxColor.Yellow; },
            { value = "Long";        color = SyntaxColor.Yellow; },
            { value = "Nothing";     color = SyntaxColor.Yellow; },
            { value = "Short";       color = SyntaxColor.Yellow; },
            { value = "String";      color = SyntaxColor.Yellow; },
            { value = "Unit";        color = SyntaxColor.Yellow; },
            { value = "abstract";    color = SyntaxColor.Orange; },
            { value = "annotation";  color = SyntaxColor.Orange; },
            { value = "as";          color = SyntaxColor.Red; },
            { value = "break";       color = SyntaxColor.Red; },
            { value = "by";          color = SyntaxColor.Red; },
            { value = "catch";       color = SyntaxColor.Red; },
            { value = "class";       color = SyntaxColor.Aqua; },
            { value = "companion";   color = SyntaxColor.Aqua; },
            { value = "const";       color = SyntaxColor.Orange; },
            { value = "constructor"; color = SyntaxColor.Aqua; },
            { value = "continue";    color = SyntaxColor.Red; },
            { value = "crossinline"; color = SyntaxColor.Orange; },
            { value = "data";        color = SyntaxColor.Orange; },
            { value = "do";          color = SyntaxColor.Red; },
            { value = "else";        color = SyntaxColor.Red; },
            { value = "enum";        color = SyntaxColor.Aqua; },
            { value = "expect";      color = SyntaxColor.Orange; },
            { value = "external";    color = SyntaxColor.Orange; },
            { value = "false";       color = SyntaxColor.Purple; },
            { value = "final";       color = SyntaxColor.Orange; },
            { value = "finally";     color = SyntaxColor.Red; },
            { value = "for";         color = SyntaxColor.Red; },
            { value = "fun";         color = SyntaxColor.Red; },
            { value = "get";         color = SyntaxColor.Orange; },
            { value = "if";          color = SyntaxColor.Red; },
            { value = "import";      color = SyntaxColor.Red; },
            { value = "in";          color = SyntaxColor.Red; },
            { value = "infix";       color = SyntaxColor.Orange; },
            { value = "init";        color = SyntaxColor.Aqua; },
            { value = "inline";      color = SyntaxColor.Orange; },
            { value = "inner";       color = SyntaxColor.Orange; },
            { value = "interface";   color = SyntaxColor.Aqua; },
            { value = "internal";    color = SyntaxColor.Orange; },
            { value = "is";          color = SyntaxColor.Red; },
            { value = "lateinit";    color = SyntaxColor.Orange; },
            { value = "noinline";    color = SyntaxColor.Orange; },
            { value = "null";        color = SyntaxColor.Purple; },
            { value = "object";      color = SyntaxColor.Aqua; },
            { value = "open";        color = SyntaxColor.Orange; },
            { value = "operator";    color = SyntaxColor.Orange; },
            { value = "out";         color = SyntaxColor.Orange; },
            { value = "override";    color = SyntaxColor.Orange; },
            { value = "package";     color = SyntaxColor.Aqua; },
            { value = "private";     color = SyntaxColor.Orange; },
            { value = "protected";   color = SyntaxColor.Orange; },
            { value = "public";      color = SyntaxColor.Orange; },
            { value = "reified";     color = SyntaxColor.Orange; },
            { value = "return";      color = SyntaxColor.Red; },
            { value = "sealed";      color = SyntaxColor.Orange; },
            { value = "set";         color = SyntaxColor.Orange; },
            { value = "super";       color = SyntaxColor.Red; },
            { value = "suspend";     color = SyntaxColor.Orange; },
            { value = "tailrec";     color = SyntaxColor.Orange; },
            { value = "this";        color = SyntaxColor.Red; },
            { value = "throw";       color = SyntaxColor.Red; },
            { value = "true";        color = SyntaxColor.Purple; },
            { value = "try";         color = SyntaxColor.Red; },
            { value = "typealias";   color = SyntaxColor.Aqua; },
            { value = "val";         color = SyntaxColor.Orange; },
            { value = "var";         color = SyntaxColor.Orange; },
            { value = "vararg";      color = SyntaxColor.Orange; },
            { value = "when";        color = SyntaxColor.Red; },
            { value = "where";       color = SyntaxColor.Red; },
            { value = "while";       color = SyntaxColor.Red; },
        ]
        max_keyword_length = 11;
        single_line_comment = "//";
        multi_line_comment_start = "/*";
        multi_line_comment_end = "*/";
        char_boundary = '\'';
        string_boundary = '\"';
        multi_line_string_boundary = "\"\"\"";
    },
    {
        name = "Lua";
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
        name = "Markdown";
        line_color_modifiers = [
            { start = "# ";      color = SyntaxColor.Yellow; },
            { start = "## ";     color = SyntaxColor.Orange; },
            { start = "### ";    color = SyntaxColor.Aqua; },
            { start = "#### ";   color = SyntaxColor.Blue; },
            { start = "##### ";  color = SyntaxColor.Blue; },
            { start = "###### "; color = SyntaxColor.Blue; },
            { start = "> ";      color = SyntaxColor.Green; },
            { start = "---";     color = SyntaxColor.Purple; },
            { start = "***";     color = SyntaxColor.Purple; },
        ]
        multi_line_string_boundary = "```";
    },
    {
        name = "ol";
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
    {
        name = "PHP";
        keywords = [
            { value = "abstract";     color = SyntaxColor.Orange; },
            { value = "and";          color = SyntaxColor.Red; },
            { value = "array";        color = SyntaxColor.Yellow; },
            { value = "as";           color = SyntaxColor.Red; },
            { value = "bool";         color = SyntaxColor.Yellow; },
            { value = "break";        color = SyntaxColor.Red; },
            { value = "callable";     color = SyntaxColor.Yellow; },
            { value = "case";         color = SyntaxColor.Red; },
            { value = "catch";        color = SyntaxColor.Red; },
            { value = "class";        color = SyntaxColor.Aqua; },
            { value = "clone";        color = SyntaxColor.Red; },
            { value = "const";        color = SyntaxColor.Orange; },
            { value = "continue";     color = SyntaxColor.Red; },
            { value = "declare";      color = SyntaxColor.Orange; },
            { value = "default";      color = SyntaxColor.Red; },
            { value = "die";          color = SyntaxColor.Red; },
            { value = "do";           color = SyntaxColor.Red; },
            { value = "echo";         color = SyntaxColor.Red; },
            { value = "else";         color = SyntaxColor.Red; },
            { value = "elseif";       color = SyntaxColor.Red; },
            { value = "empty";        color = SyntaxColor.Red; },
            { value = "enddeclare";   color = SyntaxColor.Red; },
            { value = "endfor";       color = SyntaxColor.Red; },
            { value = "endforeach";   color = SyntaxColor.Red; },
            { value = "endif";        color = SyntaxColor.Red; },
            { value = "endswitch";    color = SyntaxColor.Red; },
            { value = "endwhile";     color = SyntaxColor.Red; },
            { value = "enum";         color = SyntaxColor.Aqua; },
            { value = "eval";         color = SyntaxColor.Red; },
            { value = "exit";         color = SyntaxColor.Red; },
            { value = "extends";      color = SyntaxColor.Aqua; },
            { value = "false";        color = SyntaxColor.Purple; },
            { value = "final";        color = SyntaxColor.Orange; },
            { value = "finally";      color = SyntaxColor.Red; },
            { value = "float";        color = SyntaxColor.Yellow; },
            { value = "fn";           color = SyntaxColor.Red; },
            { value = "for";          color = SyntaxColor.Red; },
            { value = "foreach";      color = SyntaxColor.Red; },
            { value = "function";     color = SyntaxColor.Red; },
            { value = "global";       color = SyntaxColor.Orange; },
            { value = "goto";         color = SyntaxColor.Red; },
            { value = "if";           color = SyntaxColor.Red; },
            { value = "implements";   color = SyntaxColor.Aqua; },
            { value = "include";      color = SyntaxColor.Red; },
            { value = "include_once"; color = SyntaxColor.Red; },
            { value = "instanceof";   color = SyntaxColor.Red; },
            { value = "insteadof";    color = SyntaxColor.Red; },
            { value = "int";          color = SyntaxColor.Yellow; },
            { value = "interface";    color = SyntaxColor.Aqua; },
            { value = "isset";        color = SyntaxColor.Red; },
            { value = "iterable";     color = SyntaxColor.Yellow; },
            { value = "list";         color = SyntaxColor.Yellow; },
            { value = "match";        color = SyntaxColor.Red; },
            { value = "mixed";        color = SyntaxColor.Yellow; },
            { value = "namespace";    color = SyntaxColor.Aqua; },
            { value = "never";        color = SyntaxColor.Yellow; },
            { value = "new";          color = SyntaxColor.Red; },
            { value = "null";         color = SyntaxColor.Purple; },
            { value = "object";       color = SyntaxColor.Yellow; },
            { value = "or";           color = SyntaxColor.Red; },
            { value = "print";        color = SyntaxColor.Red; },
            { value = "private";      color = SyntaxColor.Orange; },
            { value = "protected";    color = SyntaxColor.Orange; },
            { value = "public";       color = SyntaxColor.Orange; },
            { value = "readonly";     color = SyntaxColor.Orange; },
            { value = "require";      color = SyntaxColor.Red; },
            { value = "require_once"; color = SyntaxColor.Red; },
            { value = "return";       color = SyntaxColor.Red; },
            { value = "self";         color = SyntaxColor.Orange; },
            { value = "static";       color = SyntaxColor.Orange; },
            { value = "string";       color = SyntaxColor.Yellow; },
            { value = "switch";       color = SyntaxColor.Red; },
            { value = "throw";        color = SyntaxColor.Red; },
            { value = "trait";        color = SyntaxColor.Aqua; },
            { value = "true";         color = SyntaxColor.Purple; },
            { value = "try";          color = SyntaxColor.Red; },
            { value = "unset";        color = SyntaxColor.Red; },
            { value = "use";          color = SyntaxColor.Red; },
            { value = "var";          color = SyntaxColor.Orange; },
            { value = "void";         color = SyntaxColor.Yellow; },
            { value = "while";        color = SyntaxColor.Red; },
            { value = "xor";          color = SyntaxColor.Red; },
            { value = "yield";        color = SyntaxColor.Red; },
        ]
        max_keyword_length = 12;
        single_line_comment = "//";
        multi_line_comment_start = "/*";
        multi_line_comment_end = "*/";
        char_boundary = '\'';
        string_boundary = '\"';
    },
    {
        name = "Python";
        keywords = [
            { value = "False";     color = SyntaxColor.Purple; },
            { value = "None";      color = SyntaxColor.Purple; },
            { value = "True";      color = SyntaxColor.Purple; },
            { value = "and";       color = SyntaxColor.Red; },
            { value = "as";        color = SyntaxColor.Red; },
            { value = "assert";    color = SyntaxColor.Red; },
            { value = "async";     color = SyntaxColor.Orange; },
            { value = "await";     color = SyntaxColor.Orange; },
            { value = "bool";      color = SyntaxColor.Yellow; },
            { value = "break";     color = SyntaxColor.Red; },
            { value = "bytearray"; color = SyntaxColor.Yellow; },
            { value = "bytes";     color = SyntaxColor.Yellow; },
            { value = "case";      color = SyntaxColor.Red; },
            { value = "class";     color = SyntaxColor.Aqua; },
            { value = "complex";   color = SyntaxColor.Yellow; },
            { value = "continue";  color = SyntaxColor.Red; },
            { value = "def";       color = SyntaxColor.Red; },
            { value = "del";       color = SyntaxColor.Red; },
            { value = "dict";      color = SyntaxColor.Yellow; },
            { value = "elif";      color = SyntaxColor.Red; },
            { value = "else";      color = SyntaxColor.Red; },
            { value = "except";    color = SyntaxColor.Red; },
            { value = "finally";   color = SyntaxColor.Red; },
            { value = "float";     color = SyntaxColor.Yellow; },
            { value = "for";       color = SyntaxColor.Red; },
            { value = "from";      color = SyntaxColor.Red; },
            { value = "frozenset"; color = SyntaxColor.Yellow; },
            { value = "global";    color = SyntaxColor.Orange; },
            { value = "if";        color = SyntaxColor.Red; },
            { value = "import";    color = SyntaxColor.Red; },
            { value = "in";        color = SyntaxColor.Red; },
            { value = "int";       color = SyntaxColor.Yellow; },
            { value = "is";        color = SyntaxColor.Red; },
            { value = "lambda";    color = SyntaxColor.Orange; },
            { value = "list";      color = SyntaxColor.Yellow; },
            { value = "match";     color = SyntaxColor.Red; },
            { value = "nonlocal";  color = SyntaxColor.Orange; },
            { value = "not";       color = SyntaxColor.Red; },
            { value = "object";    color = SyntaxColor.Yellow; },
            { value = "or";        color = SyntaxColor.Red; },
            { value = "pass";      color = SyntaxColor.Red; },
            { value = "raise";     color = SyntaxColor.Red; },
            { value = "return";    color = SyntaxColor.Red; },
            { value = "self";      color = SyntaxColor.Orange; },
            { value = "set";       color = SyntaxColor.Yellow; },
            { value = "str";       color = SyntaxColor.Yellow; },
            { value = "try";       color = SyntaxColor.Red; },
            { value = "tuple";     color = SyntaxColor.Yellow; },
            { value = "while";     color = SyntaxColor.Red; },
            { value = "with";      color = SyntaxColor.Red; },
            { value = "yield";     color = SyntaxColor.Red; },
        ]
        max_keyword_length = 9;
        single_line_comment = "#";
        char_boundary = '\'';
        string_boundary = '\"';
        multi_line_string_boundary = "\"\"\"";
    },
    {
        name = "Ruby";
        keywords = [
            { value = "BEGIN";            color = SyntaxColor.Orange; },
            { value = "END";              color = SyntaxColor.Orange; },
            { value = "alias";            color = SyntaxColor.Orange; },
            { value = "and";              color = SyntaxColor.Red; },
            { value = "begin";            color = SyntaxColor.Red; },
            { value = "break";            color = SyntaxColor.Red; },
            { value = "case";             color = SyntaxColor.Red; },
            { value = "class";            color = SyntaxColor.Aqua; },
            { value = "def";              color = SyntaxColor.Red; },
            { value = "defined";          color = SyntaxColor.Red; },
            { value = "do";               color = SyntaxColor.Red; },
            { value = "else";             color = SyntaxColor.Red; },
            { value = "elsif";            color = SyntaxColor.Red; },
            { value = "end";              color = SyntaxColor.Red; },
            { value = "ensure";           color = SyntaxColor.Red; },
            { value = "false";            color = SyntaxColor.Purple; },
            { value = "for";              color = SyntaxColor.Red; },
            { value = "if";               color = SyntaxColor.Red; },
            { value = "in";               color = SyntaxColor.Red; },
            { value = "module";           color = SyntaxColor.Aqua; },
            { value = "next";             color = SyntaxColor.Red; },
            { value = "nil";              color = SyntaxColor.Purple; },
            { value = "not";              color = SyntaxColor.Red; },
            { value = "or";               color = SyntaxColor.Red; },
            { value = "private";          color = SyntaxColor.Orange; },
            { value = "protected";        color = SyntaxColor.Orange; },
            { value = "public";           color = SyntaxColor.Orange; },
            { value = "redo";             color = SyntaxColor.Red; },
            { value = "require";          color = SyntaxColor.Red; },
            { value = "require_relative"; color = SyntaxColor.Red; },
            { value = "rescue";           color = SyntaxColor.Red; },
            { value = "retry";            color = SyntaxColor.Red; },
            { value = "return";           color = SyntaxColor.Red; },
            { value = "self";             color = SyntaxColor.Orange; },
            { value = "super";            color = SyntaxColor.Red; },
            { value = "then";             color = SyntaxColor.Red; },
            { value = "true";             color = SyntaxColor.Purple; },
            { value = "undef";            color = SyntaxColor.Red; },
            { value = "unless";           color = SyntaxColor.Red; },
            { value = "until";            color = SyntaxColor.Red; },
            { value = "when";             color = SyntaxColor.Red; },
            { value = "while";            color = SyntaxColor.Red; },
            { value = "yield";            color = SyntaxColor.Red; },
        ]
        max_keyword_length = 16;
        single_line_comment = "#";
        char_boundary = '\'';
        string_boundary = '\"';
    },
    {
        name = "Rust";
        keywords = [
            { value = "Self";     color = SyntaxColor.Yellow; },
            { value = "as";       color = SyntaxColor.Red; },
            { value = "async";    color = SyntaxColor.Orange; },
            { value = "await";    color = SyntaxColor.Orange; },
            { value = "bool";     color = SyntaxColor.Yellow; },
            { value = "break";    color = SyntaxColor.Red; },
            { value = "char";     color = SyntaxColor.Yellow; },
            { value = "const";    color = SyntaxColor.Orange; },
            { value = "continue"; color = SyntaxColor.Red; },
            { value = "crate";    color = SyntaxColor.Aqua; },
            { value = "dyn";      color = SyntaxColor.Orange; },
            { value = "else";     color = SyntaxColor.Red; },
            { value = "enum";     color = SyntaxColor.Aqua; },
            { value = "extern";   color = SyntaxColor.Orange; },
            { value = "f32";      color = SyntaxColor.Yellow; },
            { value = "f64";      color = SyntaxColor.Yellow; },
            { value = "false";    color = SyntaxColor.Purple; },
            { value = "fn";       color = SyntaxColor.Red; },
            { value = "for";      color = SyntaxColor.Red; },
            { value = "i128";     color = SyntaxColor.Yellow; },
            { value = "i16";      color = SyntaxColor.Yellow; },
            { value = "i32";      color = SyntaxColor.Yellow; },
            { value = "i64";      color = SyntaxColor.Yellow; },
            { value = "i8";       color = SyntaxColor.Yellow; },
            { value = "if";       color = SyntaxColor.Red; },
            { value = "impl";     color = SyntaxColor.Aqua; },
            { value = "in";       color = SyntaxColor.Red; },
            { value = "isize";    color = SyntaxColor.Yellow; },
            { value = "let";      color = SyntaxColor.Orange; },
            { value = "loop";     color = SyntaxColor.Red; },
            { value = "match";    color = SyntaxColor.Red; },
            { value = "mod";      color = SyntaxColor.Aqua; },
            { value = "move";     color = SyntaxColor.Orange; },
            { value = "mut";      color = SyntaxColor.Orange; },
            { value = "pub";      color = SyntaxColor.Orange; },
            { value = "ref";      color = SyntaxColor.Orange; },
            { value = "return";   color = SyntaxColor.Red; },
            { value = "self";     color = SyntaxColor.Orange; },
            { value = "static";   color = SyntaxColor.Orange; },
            { value = "str";      color = SyntaxColor.Yellow; },
            { value = "struct";   color = SyntaxColor.Aqua; },
            { value = "super";    color = SyntaxColor.Red; },
            { value = "trait";    color = SyntaxColor.Aqua; },
            { value = "true";     color = SyntaxColor.Purple; },
            { value = "type";     color = SyntaxColor.Aqua; },
            { value = "u128";     color = SyntaxColor.Yellow; },
            { value = "u16";      color = SyntaxColor.Yellow; },
            { value = "u32";      color = SyntaxColor.Yellow; },
            { value = "u64";      color = SyntaxColor.Yellow; },
            { value = "u8";       color = SyntaxColor.Yellow; },
            { value = "unsafe";   color = SyntaxColor.Orange; },
            { value = "use";      color = SyntaxColor.Red; },
            { value = "usize";    color = SyntaxColor.Yellow; },
            { value = "where";    color = SyntaxColor.Red; },
            { value = "while";    color = SyntaxColor.Red; },
        ]
        max_keyword_length = 8;
        single_line_comment = "//";
        multi_line_comment_start = "/*";
        multi_line_comment_end = "*/";
        string_boundary = '\"';
    },
    {
        name = "Shell";
        keywords = [
            { value = "alias";    color = SyntaxColor.Orange; },
            { value = "break";    color = SyntaxColor.Red; },
            { value = "case";     color = SyntaxColor.Red; },
            { value = "continue"; color = SyntaxColor.Red; },
            { value = "declare";  color = SyntaxColor.Orange; },
            { value = "do";       color = SyntaxColor.Red; },
            { value = "done";     color = SyntaxColor.Red; },
            { value = "echo";     color = SyntaxColor.Aqua; },
            { value = "elif";     color = SyntaxColor.Red; },
            { value = "else";     color = SyntaxColor.Red; },
            { value = "esac";     color = SyntaxColor.Red; },
            { value = "eval";     color = SyntaxColor.Orange; },
            { value = "exec";     color = SyntaxColor.Orange; },
            { value = "exit";     color = SyntaxColor.Red; },
            { value = "export";   color = SyntaxColor.Orange; },
            { value = "false";    color = SyntaxColor.Purple; },
            { value = "fi";       color = SyntaxColor.Red; },
            { value = "for";      color = SyntaxColor.Red; },
            { value = "function"; color = SyntaxColor.Red; },
            { value = "if";       color = SyntaxColor.Red; },
            { value = "in";       color = SyntaxColor.Red; },
            { value = "local";    color = SyntaxColor.Orange; },
            { value = "printf";   color = SyntaxColor.Aqua; },
            { value = "read";     color = SyntaxColor.Aqua; },
            { value = "readonly"; color = SyntaxColor.Orange; },
            { value = "return";   color = SyntaxColor.Red; },
            { value = "select";   color = SyntaxColor.Red; },
            { value = "set";      color = SyntaxColor.Orange; },
            { value = "shift";    color = SyntaxColor.Orange; },
            { value = "source";   color = SyntaxColor.Red; },
            { value = "then";     color = SyntaxColor.Red; },
            { value = "trap";     color = SyntaxColor.Orange; },
            { value = "true";     color = SyntaxColor.Purple; },
            { value = "typeset";  color = SyntaxColor.Orange; },
            { value = "unset";    color = SyntaxColor.Orange; },
            { value = "until";    color = SyntaxColor.Red; },
            { value = "while";    color = SyntaxColor.Red; },
        ]
        max_keyword_length = 8;
        single_line_comment = "#";
        char_boundary = '\'';
        string_boundary = '\"';
    },
    {
        name = "SQL";
        keywords = [
            { value = "ADD";        color = SyntaxColor.Red; },
            { value = "ALL";        color = SyntaxColor.Orange; },
            { value = "ALTER";      color = SyntaxColor.Red; },
            { value = "AND";        color = SyntaxColor.Red; },
            { value = "AS";         color = SyntaxColor.Red; },
            { value = "ASC";        color = SyntaxColor.Orange; },
            { value = "BETWEEN";    color = SyntaxColor.Red; },
            { value = "BIGINT";     color = SyntaxColor.Yellow; },
            { value = "BOOLEAN";    color = SyntaxColor.Yellow; },
            { value = "BY";         color = SyntaxColor.Red; },
            { value = "CASE";       color = SyntaxColor.Red; },
            { value = "CHAR";       color = SyntaxColor.Yellow; },
            { value = "CHECK";      color = SyntaxColor.Orange; },
            { value = "COLUMN";     color = SyntaxColor.Aqua; },
            { value = "CONSTRAINT"; color = SyntaxColor.Orange; },
            { value = "CREATE";     color = SyntaxColor.Red; },
            { value = "DATABASE";   color = SyntaxColor.Aqua; },
            { value = "DATE";       color = SyntaxColor.Yellow; },
            { value = "DECIMAL";    color = SyntaxColor.Yellow; },
            { value = "DEFAULT";    color = SyntaxColor.Orange; },
            { value = "DELETE";     color = SyntaxColor.Red; },
            { value = "DESC";       color = SyntaxColor.Orange; },
            { value = "DISTINCT";   color = SyntaxColor.Orange; },
            { value = "DROP";       color = SyntaxColor.Red; },
            { value = "ELSE";       color = SyntaxColor.Red; },
            { value = "END";        color = SyntaxColor.Red; },
            { value = "EXISTS";     color = SyntaxColor.Red; },
            { value = "FALSE";      color = SyntaxColor.Purple; },
            { value = "FLOAT";      color = SyntaxColor.Yellow; },
            { value = "FOREIGN";    color = SyntaxColor.Orange; },
            { value = "FROM";       color = SyntaxColor.Red; },
            { value = "FULL";       color = SyntaxColor.Orange; },
            { value = "GROUP";      color = SyntaxColor.Red; },
            { value = "HAVING";     color = SyntaxColor.Red; },
            { value = "IN";         color = SyntaxColor.Red; },
            { value = "INDEX";      color = SyntaxColor.Aqua; },
            { value = "INNER";      color = SyntaxColor.Orange; },
            { value = "INSERT";     color = SyntaxColor.Red; },
            { value = "INT";        color = SyntaxColor.Yellow; },
            { value = "INTEGER";    color = SyntaxColor.Yellow; },
            { value = "INTO";       color = SyntaxColor.Red; },
            { value = "IS";         color = SyntaxColor.Red; },
            { value = "JOIN";       color = SyntaxColor.Red; },
            { value = "KEY";        color = SyntaxColor.Orange; },
            { value = "LEFT";       color = SyntaxColor.Orange; },
            { value = "LIKE";       color = SyntaxColor.Red; },
            { value = "LIMIT";      color = SyntaxColor.Red; },
            { value = "NOT";        color = SyntaxColor.Red; },
            { value = "NULL";       color = SyntaxColor.Purple; },
            { value = "OFFSET";     color = SyntaxColor.Red; },
            { value = "ON";         color = SyntaxColor.Red; },
            { value = "OR";         color = SyntaxColor.Red; },
            { value = "ORDER";      color = SyntaxColor.Red; },
            { value = "OUTER";      color = SyntaxColor.Orange; },
            { value = "PRIMARY";    color = SyntaxColor.Orange; },
            { value = "REFERENCES"; color = SyntaxColor.Orange; },
            { value = "RIGHT";      color = SyntaxColor.Orange; },
            { value = "SELECT";     color = SyntaxColor.Red; },
            { value = "SET";        color = SyntaxColor.Red; },
            { value = "TABLE";      color = SyntaxColor.Aqua; },
            { value = "TEXT";       color = SyntaxColor.Yellow; },
            { value = "THEN";       color = SyntaxColor.Red; },
            { value = "TIMESTAMP";  color = SyntaxColor.Yellow; },
            { value = "TRUE";       color = SyntaxColor.Purple; },
            { value = "UNION";      color = SyntaxColor.Red; },
            { value = "UNIQUE";     color = SyntaxColor.Orange; },
            { value = "UPDATE";     color = SyntaxColor.Red; },
            { value = "VALUES";     color = SyntaxColor.Red; },
            { value = "VARCHAR";    color = SyntaxColor.Yellow; },
            { value = "VIEW";       color = SyntaxColor.Aqua; },
            { value = "WHEN";       color = SyntaxColor.Red; },
            { value = "WHERE";      color = SyntaxColor.Red; },
            { value = "WITH";       color = SyntaxColor.Red; },
            { value = "add";        color = SyntaxColor.Red; },
            { value = "all";        color = SyntaxColor.Orange; },
            { value = "alter";      color = SyntaxColor.Red; },
            { value = "and";        color = SyntaxColor.Red; },
            { value = "as";         color = SyntaxColor.Red; },
            { value = "asc";        color = SyntaxColor.Orange; },
            { value = "between";    color = SyntaxColor.Red; },
            { value = "bigint";     color = SyntaxColor.Yellow; },
            { value = "boolean";    color = SyntaxColor.Yellow; },
            { value = "by";         color = SyntaxColor.Red; },
            { value = "case";       color = SyntaxColor.Red; },
            { value = "char";       color = SyntaxColor.Yellow; },
            { value = "check";      color = SyntaxColor.Orange; },
            { value = "column";     color = SyntaxColor.Aqua; },
            { value = "constraint"; color = SyntaxColor.Orange; },
            { value = "create";     color = SyntaxColor.Red; },
            { value = "database";   color = SyntaxColor.Aqua; },
            { value = "date";       color = SyntaxColor.Yellow; },
            { value = "decimal";    color = SyntaxColor.Yellow; },
            { value = "default";    color = SyntaxColor.Orange; },
            { value = "delete";     color = SyntaxColor.Red; },
            { value = "desc";       color = SyntaxColor.Orange; },
            { value = "distinct";   color = SyntaxColor.Orange; },
            { value = "drop";       color = SyntaxColor.Red; },
            { value = "else";       color = SyntaxColor.Red; },
            { value = "end";        color = SyntaxColor.Red; },
            { value = "exists";     color = SyntaxColor.Red; },
            { value = "false";      color = SyntaxColor.Purple; },
            { value = "float";      color = SyntaxColor.Yellow; },
            { value = "foreign";    color = SyntaxColor.Orange; },
            { value = "from";       color = SyntaxColor.Red; },
            { value = "full";       color = SyntaxColor.Orange; },
            { value = "group";      color = SyntaxColor.Red; },
            { value = "having";     color = SyntaxColor.Red; },
            { value = "in";         color = SyntaxColor.Red; },
            { value = "index";      color = SyntaxColor.Aqua; },
            { value = "inner";      color = SyntaxColor.Orange; },
            { value = "insert";     color = SyntaxColor.Red; },
            { value = "int";        color = SyntaxColor.Yellow; },
            { value = "integer";    color = SyntaxColor.Yellow; },
            { value = "into";       color = SyntaxColor.Red; },
            { value = "is";         color = SyntaxColor.Red; },
            { value = "join";       color = SyntaxColor.Red; },
            { value = "key";        color = SyntaxColor.Orange; },
            { value = "left";       color = SyntaxColor.Orange; },
            { value = "like";       color = SyntaxColor.Red; },
            { value = "limit";      color = SyntaxColor.Red; },
            { value = "not";        color = SyntaxColor.Red; },
            { value = "null";       color = SyntaxColor.Purple; },
            { value = "offset";     color = SyntaxColor.Red; },
            { value = "on";         color = SyntaxColor.Red; },
            { value = "or";         color = SyntaxColor.Red; },
            { value = "order";      color = SyntaxColor.Red; },
            { value = "outer";      color = SyntaxColor.Orange; },
            { value = "primary";    color = SyntaxColor.Orange; },
            { value = "references"; color = SyntaxColor.Orange; },
            { value = "right";      color = SyntaxColor.Orange; },
            { value = "select";     color = SyntaxColor.Red; },
            { value = "set";        color = SyntaxColor.Red; },
            { value = "table";      color = SyntaxColor.Aqua; },
            { value = "text";       color = SyntaxColor.Yellow; },
            { value = "then";       color = SyntaxColor.Red; },
            { value = "timestamp";  color = SyntaxColor.Yellow; },
            { value = "true";       color = SyntaxColor.Purple; },
            { value = "union";      color = SyntaxColor.Red; },
            { value = "unique";     color = SyntaxColor.Orange; },
            { value = "update";     color = SyntaxColor.Red; },
            { value = "values";     color = SyntaxColor.Red; },
            { value = "varchar";    color = SyntaxColor.Yellow; },
            { value = "view";       color = SyntaxColor.Aqua; },
            { value = "when";       color = SyntaxColor.Red; },
            { value = "where";      color = SyntaxColor.Red; },
            { value = "with";       color = SyntaxColor.Red; },
        ]
        max_keyword_length = 10;
        single_line_comment = "--";
        multi_line_comment_start = "/*";
        multi_line_comment_end = "*/";
        char_boundary = '\'';
        string_boundary = '\"';
    },
    {
        name = "Swift";
        keywords = [
            { value = "Any";            color = SyntaxColor.Yellow; },
            { value = "Bool";           color = SyntaxColor.Yellow; },
            { value = "Character";      color = SyntaxColor.Yellow; },
            { value = "Double";         color = SyntaxColor.Yellow; },
            { value = "Float";          color = SyntaxColor.Yellow; },
            { value = "Int";            color = SyntaxColor.Yellow; },
            { value = "Int16";          color = SyntaxColor.Yellow; },
            { value = "Int32";          color = SyntaxColor.Yellow; },
            { value = "Int64";          color = SyntaxColor.Yellow; },
            { value = "Int8";           color = SyntaxColor.Yellow; },
            { value = "Self";           color = SyntaxColor.Yellow; },
            { value = "String";         color = SyntaxColor.Yellow; },
            { value = "UInt";           color = SyntaxColor.Yellow; },
            { value = "UInt16";         color = SyntaxColor.Yellow; },
            { value = "UInt32";         color = SyntaxColor.Yellow; },
            { value = "UInt64";         color = SyntaxColor.Yellow; },
            { value = "UInt8";          color = SyntaxColor.Yellow; },
            { value = "Void";           color = SyntaxColor.Yellow; },
            { value = "actor";          color = SyntaxColor.Aqua; },
            { value = "as";             color = SyntaxColor.Red; },
            { value = "associatedtype"; color = SyntaxColor.Aqua; },
            { value = "async";          color = SyntaxColor.Orange; },
            { value = "await";          color = SyntaxColor.Orange; },
            { value = "break";          color = SyntaxColor.Red; },
            { value = "case";           color = SyntaxColor.Red; },
            { value = "catch";          color = SyntaxColor.Red; },
            { value = "class";          color = SyntaxColor.Aqua; },
            { value = "continue";       color = SyntaxColor.Red; },
            { value = "default";        color = SyntaxColor.Red; },
            { value = "defer";          color = SyntaxColor.Orange; },
            { value = "deinit";         color = SyntaxColor.Aqua; },
            { value = "do";             color = SyntaxColor.Red; },
            { value = "else";           color = SyntaxColor.Red; },
            { value = "enum";           color = SyntaxColor.Aqua; },
            { value = "extension";      color = SyntaxColor.Aqua; },
            { value = "fallthrough";    color = SyntaxColor.Red; },
            { value = "false";          color = SyntaxColor.Purple; },
            { value = "fileprivate";    color = SyntaxColor.Orange; },
            { value = "final";          color = SyntaxColor.Orange; },
            { value = "for";            color = SyntaxColor.Red; },
            { value = "func";           color = SyntaxColor.Red; },
            { value = "guard";          color = SyntaxColor.Red; },
            { value = "if";             color = SyntaxColor.Red; },
            { value = "import";         color = SyntaxColor.Red; },
            { value = "in";             color = SyntaxColor.Red; },
            { value = "indirect";       color = SyntaxColor.Orange; },
            { value = "infix";          color = SyntaxColor.Orange; },
            { value = "init";           color = SyntaxColor.Aqua; },
            { value = "inout";          color = SyntaxColor.Orange; },
            { value = "internal";       color = SyntaxColor.Orange; },
            { value = "is";             color = SyntaxColor.Red; },
            { value = "lazy";           color = SyntaxColor.Orange; },
            { value = "let";            color = SyntaxColor.Orange; },
            { value = "mutating";       color = SyntaxColor.Orange; },
            { value = "nil";            color = SyntaxColor.Purple; },
            { value = "nonmutating";    color = SyntaxColor.Orange; },
            { value = "open";           color = SyntaxColor.Orange; },
            { value = "operator";       color = SyntaxColor.Orange; },
            { value = "optional";       color = SyntaxColor.Orange; },
            { value = "override";       color = SyntaxColor.Orange; },
            { value = "postfix";        color = SyntaxColor.Orange; },
            { value = "prefix";         color = SyntaxColor.Orange; },
            { value = "private";        color = SyntaxColor.Orange; },
            { value = "protocol";       color = SyntaxColor.Aqua; },
            { value = "public";         color = SyntaxColor.Orange; },
            { value = "repeat";         color = SyntaxColor.Red; },
            { value = "required";       color = SyntaxColor.Orange; },
            { value = "rethrows";       color = SyntaxColor.Red; },
            { value = "return";         color = SyntaxColor.Red; },
            { value = "self";           color = SyntaxColor.Orange; },
            { value = "some";           color = SyntaxColor.Orange; },
            { value = "static";         color = SyntaxColor.Orange; },
            { value = "struct";         color = SyntaxColor.Aqua; },
            { value = "subscript";      color = SyntaxColor.Aqua; },
            { value = "super";          color = SyntaxColor.Red; },
            { value = "switch";         color = SyntaxColor.Red; },
            { value = "throw";          color = SyntaxColor.Red; },
            { value = "throws";         color = SyntaxColor.Red; },
            { value = "true";           color = SyntaxColor.Purple; },
            { value = "try";            color = SyntaxColor.Red; },
            { value = "typealias";      color = SyntaxColor.Aqua; },
            { value = "unowned";        color = SyntaxColor.Orange; },
            { value = "var";            color = SyntaxColor.Orange; },
            { value = "weak";           color = SyntaxColor.Orange; },
            { value = "where";          color = SyntaxColor.Red; },
            { value = "while";          color = SyntaxColor.Red; },
        ]
        max_keyword_length = 14;
        single_line_comment = "//";
        multi_line_comment_start = "/*";
        multi_line_comment_end = "*/";
        string_boundary = '\"';
        multi_line_string_boundary = "\"\"\"";
    },
    {
        name = "TOML";
        line_color_modifiers = [
            { start = "["; color = SyntaxColor.Aqua; },
        ]
        keywords = [
            { value = "false"; color = SyntaxColor.Purple; },
            { value = "inf";   color = SyntaxColor.Purple; },
            { value = "nan";   color = SyntaxColor.Purple; },
            { value = "true";  color = SyntaxColor.Purple; },
        ]
        max_keyword_length = 5;
        single_line_comment = "#";
        char_boundary = '\'';
        string_boundary = '\"';
        multi_line_string_boundary = "\"\"\"";
    },
    {
        name = "TypeScript";
        keywords = [
            { value = "Infinity";   color = SyntaxColor.Purple; },
            { value = "NaN";        color = SyntaxColor.Purple; },
            { value = "abstract";   color = SyntaxColor.Orange; },
            { value = "any";        color = SyntaxColor.Yellow; },
            { value = "as";         color = SyntaxColor.Red; },
            { value = "asserts";    color = SyntaxColor.Orange; },
            { value = "async";      color = SyntaxColor.Orange; },
            { value = "await";      color = SyntaxColor.Orange; },
            { value = "bigint";     color = SyntaxColor.Yellow; },
            { value = "boolean";    color = SyntaxColor.Yellow; },
            { value = "break";      color = SyntaxColor.Red; },
            { value = "case";       color = SyntaxColor.Red; },
            { value = "catch";      color = SyntaxColor.Red; },
            { value = "class";      color = SyntaxColor.Aqua; },
            { value = "const";      color = SyntaxColor.Orange; },
            { value = "continue";   color = SyntaxColor.Red; },
            { value = "debugger";   color = SyntaxColor.Orange; },
            { value = "declare";    color = SyntaxColor.Orange; },
            { value = "default";    color = SyntaxColor.Red; },
            { value = "delete";     color = SyntaxColor.Red; },
            { value = "do";         color = SyntaxColor.Red; },
            { value = "else";       color = SyntaxColor.Red; },
            { value = "enum";       color = SyntaxColor.Aqua; },
            { value = "export";     color = SyntaxColor.Red; },
            { value = "extends";    color = SyntaxColor.Aqua; },
            { value = "false";      color = SyntaxColor.Purple; },
            { value = "finally";    color = SyntaxColor.Red; },
            { value = "for";        color = SyntaxColor.Red; },
            { value = "from";       color = SyntaxColor.Red; },
            { value = "function";   color = SyntaxColor.Red; },
            { value = "get";        color = SyntaxColor.Orange; },
            { value = "if";         color = SyntaxColor.Red; },
            { value = "implements"; color = SyntaxColor.Aqua; },
            { value = "import";     color = SyntaxColor.Red; },
            { value = "in";         color = SyntaxColor.Red; },
            { value = "infer";      color = SyntaxColor.Orange; },
            { value = "instanceof"; color = SyntaxColor.Red; },
            { value = "interface";  color = SyntaxColor.Aqua; },
            { value = "is";         color = SyntaxColor.Red; },
            { value = "keyof";      color = SyntaxColor.Orange; },
            { value = "let";        color = SyntaxColor.Orange; },
            { value = "module";     color = SyntaxColor.Aqua; },
            { value = "namespace";  color = SyntaxColor.Aqua; },
            { value = "never";      color = SyntaxColor.Yellow; },
            { value = "new";        color = SyntaxColor.Red; },
            { value = "null";       color = SyntaxColor.Purple; },
            { value = "number";     color = SyntaxColor.Yellow; },
            { value = "object";     color = SyntaxColor.Yellow; },
            { value = "of";         color = SyntaxColor.Red; },
            { value = "override";   color = SyntaxColor.Orange; },
            { value = "private";    color = SyntaxColor.Orange; },
            { value = "protected";  color = SyntaxColor.Orange; },
            { value = "public";     color = SyntaxColor.Orange; },
            { value = "readonly";   color = SyntaxColor.Orange; },
            { value = "return";     color = SyntaxColor.Red; },
            { value = "satisfies";  color = SyntaxColor.Red; },
            { value = "set";        color = SyntaxColor.Orange; },
            { value = "static";     color = SyntaxColor.Orange; },
            { value = "string";     color = SyntaxColor.Yellow; },
            { value = "super";      color = SyntaxColor.Red; },
            { value = "switch";     color = SyntaxColor.Red; },
            { value = "symbol";     color = SyntaxColor.Yellow; },
            { value = "this";       color = SyntaxColor.Red; },
            { value = "throw";      color = SyntaxColor.Red; },
            { value = "true";       color = SyntaxColor.Purple; },
            { value = "try";        color = SyntaxColor.Red; },
            { value = "type";       color = SyntaxColor.Aqua; },
            { value = "typeof";     color = SyntaxColor.Red; },
            { value = "undefined";  color = SyntaxColor.Purple; },
            { value = "unique";     color = SyntaxColor.Orange; },
            { value = "unknown";    color = SyntaxColor.Yellow; },
            { value = "var";        color = SyntaxColor.Orange; },
            { value = "void";       color = SyntaxColor.Yellow; },
            { value = "while";      color = SyntaxColor.Red; },
            { value = "with";       color = SyntaxColor.Red; },
            { value = "yield";      color = SyntaxColor.Red; },
        ]
        max_keyword_length = 10;
        single_line_comment = "//";
        multi_line_comment_start = "/*";
        multi_line_comment_end = "*/";
        char_boundary = '\'';
        string_boundary = '\"';
        multi_line_string_boundary = "`";
    },
    {
        name = "YAML";
        keywords = [
            { value = "FALSE"; color = SyntaxColor.Purple; },
            { value = "False"; color = SyntaxColor.Purple; },
            { value = "NO";    color = SyntaxColor.Purple; },
            { value = "NULL";  color = SyntaxColor.Purple; },
            { value = "No";    color = SyntaxColor.Purple; },
            { value = "Null";  color = SyntaxColor.Purple; },
            { value = "OFF";   color = SyntaxColor.Purple; },
            { value = "ON";    color = SyntaxColor.Purple; },
            { value = "Off";   color = SyntaxColor.Purple; },
            { value = "On";    color = SyntaxColor.Purple; },
            { value = "TRUE";  color = SyntaxColor.Purple; },
            { value = "True";  color = SyntaxColor.Purple; },
            { value = "YES";   color = SyntaxColor.Purple; },
            { value = "Yes";   color = SyntaxColor.Purple; },
            { value = "false"; color = SyntaxColor.Purple; },
            { value = "no";    color = SyntaxColor.Purple; },
            { value = "null";  color = SyntaxColor.Purple; },
            { value = "off";   color = SyntaxColor.Purple; },
            { value = "on";    color = SyntaxColor.Purple; },
            { value = "true";  color = SyntaxColor.Purple; },
            { value = "yes";   color = SyntaxColor.Purple; },
        ]
        max_keyword_length = 5;
        single_line_comment = "#";
        char_boundary = '\'';
        string_boundary = '\"';
    },
    {
        name = "Zig";
        keywords = [
            { value = "addrspace";      color = SyntaxColor.Orange; },
            { value = "align";          color = SyntaxColor.Orange; },
            { value = "allowzero";      color = SyntaxColor.Orange; },
            { value = "and";            color = SyntaxColor.Red; },
            { value = "anyerror";       color = SyntaxColor.Yellow; },
            { value = "anyframe";       color = SyntaxColor.Yellow; },
            { value = "anyopaque";      color = SyntaxColor.Yellow; },
            { value = "anytype";        color = SyntaxColor.Yellow; },
            { value = "asm";            color = SyntaxColor.Orange; },
            { value = "async";          color = SyntaxColor.Orange; },
            { value = "await";          color = SyntaxColor.Orange; },
            { value = "bool";           color = SyntaxColor.Yellow; },
            { value = "break";          color = SyntaxColor.Red; },
            { value = "callconv";       color = SyntaxColor.Orange; },
            { value = "catch";          color = SyntaxColor.Red; },
            { value = "comptime";       color = SyntaxColor.Orange; },
            { value = "comptime_float"; color = SyntaxColor.Yellow; },
            { value = "comptime_int";   color = SyntaxColor.Yellow; },
            { value = "const";          color = SyntaxColor.Orange; },
            { value = "continue";       color = SyntaxColor.Red; },
            { value = "defer";          color = SyntaxColor.Orange; },
            { value = "else";           color = SyntaxColor.Red; },
            { value = "enum";           color = SyntaxColor.Aqua; },
            { value = "errdefer";       color = SyntaxColor.Orange; },
            { value = "error";          color = SyntaxColor.Aqua; },
            { value = "export";         color = SyntaxColor.Orange; },
            { value = "extern";         color = SyntaxColor.Orange; },
            { value = "f128";           color = SyntaxColor.Yellow; },
            { value = "f16";            color = SyntaxColor.Yellow; },
            { value = "f32";            color = SyntaxColor.Yellow; },
            { value = "f64";            color = SyntaxColor.Yellow; },
            { value = "false";          color = SyntaxColor.Purple; },
            { value = "fn";             color = SyntaxColor.Red; },
            { value = "for";            color = SyntaxColor.Red; },
            { value = "i128";           color = SyntaxColor.Yellow; },
            { value = "i16";            color = SyntaxColor.Yellow; },
            { value = "i32";            color = SyntaxColor.Yellow; },
            { value = "i64";            color = SyntaxColor.Yellow; },
            { value = "i8";             color = SyntaxColor.Yellow; },
            { value = "if";             color = SyntaxColor.Red; },
            { value = "inline";         color = SyntaxColor.Orange; },
            { value = "isize";          color = SyntaxColor.Yellow; },
            { value = "linksection";    color = SyntaxColor.Orange; },
            { value = "noalias";        color = SyntaxColor.Orange; },
            { value = "noinline";       color = SyntaxColor.Orange; },
            { value = "noreturn";       color = SyntaxColor.Yellow; },
            { value = "nosuspend";      color = SyntaxColor.Orange; },
            { value = "null";           color = SyntaxColor.Purple; },
            { value = "opaque";         color = SyntaxColor.Aqua; },
            { value = "or";             color = SyntaxColor.Red; },
            { value = "orelse";         color = SyntaxColor.Red; },
            { value = "packed";         color = SyntaxColor.Orange; },
            { value = "pub";            color = SyntaxColor.Orange; },
            { value = "resume";         color = SyntaxColor.Red; },
            { value = "return";         color = SyntaxColor.Red; },
            { value = "struct";         color = SyntaxColor.Aqua; },
            { value = "suspend";        color = SyntaxColor.Red; },
            { value = "switch";         color = SyntaxColor.Red; },
            { value = "test";           color = SyntaxColor.Aqua; },
            { value = "threadlocal";    color = SyntaxColor.Orange; },
            { value = "true";           color = SyntaxColor.Purple; },
            { value = "try";            color = SyntaxColor.Red; },
            { value = "type";           color = SyntaxColor.Yellow; },
            { value = "u128";           color = SyntaxColor.Yellow; },
            { value = "u16";            color = SyntaxColor.Yellow; },
            { value = "u32";            color = SyntaxColor.Yellow; },
            { value = "u64";            color = SyntaxColor.Yellow; },
            { value = "u8";             color = SyntaxColor.Yellow; },
            { value = "undefined";      color = SyntaxColor.Purple; },
            { value = "union";          color = SyntaxColor.Aqua; },
            { value = "unreachable";    color = SyntaxColor.Purple; },
            { value = "usingnamespace"; color = SyntaxColor.Red; },
            { value = "usize";          color = SyntaxColor.Yellow; },
            { value = "var";            color = SyntaxColor.Orange; },
            { value = "void";           color = SyntaxColor.Yellow; },
            { value = "volatile";       color = SyntaxColor.Orange; },
            { value = "while";          color = SyntaxColor.Red; },
        ]
        max_keyword_length = 14;
        single_line_comment = "//";
        char_boundary = '\'';
        string_boundary = '\"';
    },
]
