#pragma once

/* Just enough JSON for the event bus: one flat object, values that are a
 * boolean, a finite number or a short string. The mod's own protocol is the only
 * input, so nesting, arrays and escapes are deliberately unsupported; a payload
 * that does not fit returns "not found" and the caller keeps its current value.
 */

#include <cmath>
#include <cstddef>
#include <cstdlib>
#include <cstring>
#include <string_view>

namespace vm::jsonlite {

enum class Type { None, Bool, Number, String, Null };

struct Value {
    Type type = Type::None;
    bool boolean = false;
    double number = 0.0;
    std::string_view text{};
};

inline bool is_space(char c) noexcept
{
    return c == ' ' || c == '\t' || c == '\n' || c == '\r';
}

inline void skip_space(std::string_view s, std::size_t &i) noexcept
{
    while (i < s.size() && is_space(s[i]))
        ++i;
}

inline bool read_string(std::string_view s, std::size_t &i, std::string_view &out) noexcept
{
    if (i >= s.size() || s[i] != '"')
        return false;
    ++i;
    const std::size_t start = i;
    while (i < s.size()) {
        const char c = s[i];
        if (c == '\\') {
            // Escapes are not part of the protocol; skip the escaped character so
            // a quoted value still scans, but do not unescape it.
            i += 2;
            continue;
        }
        if (c == '"') {
            out = s.substr(start, i - start);
            ++i;
            return true;
        }
        ++i;
    }
    return false;
}

// Reads one flat object. Returns true when `key` is present and its value
// parsed. The first matching key wins.
inline bool find(std::string_view object, std::string_view key, Value &out) noexcept
{
    std::size_t i = 0;
    skip_space(object, i);
    if (i >= object.size() || object[i] != '{')
        return false;
    ++i;

    while (true) {
        skip_space(object, i);
        if (i >= object.size())
            return false;
        if (object[i] == '}') {
            return false;
        }
        if (object[i] == ',') {
            ++i;
            skip_space(object, i);
        }

        std::string_view name;
        if (!read_string(object, i, name))
            return false;
        skip_space(object, i);
        if (i >= object.size() || object[i] != ':')
            return false;
        ++i;
        skip_space(object, i);
        if (i >= object.size())
            return false;

        Value value;
        if (object[i] == '"') {
            std::string_view text;
            if (!read_string(object, i, text))
                return false;
            value.type = Type::String;
            value.text = text;
        } else {
            const std::size_t start = i;
            while (i < object.size() && object[i] != ',' && object[i] != '}')
                ++i;
            std::size_t end = i;
            while (end > start && is_space(object[end - 1]))
                --end;
            const std::string_view token = object.substr(start, end - start);

            if (token == "true") {
                value.type = Type::Bool;
                value.boolean = true;
            } else if (token == "false") {
                value.type = Type::Bool;
                value.boolean = false;
            } else if (token == "null") {
                value.type = Type::Null;
            } else {
                char buffer[64];
                if (token.empty() || token.size() >= sizeof buffer)
                    return false;
                std::memcpy(buffer, token.data(), token.size());
                buffer[token.size()] = '\0';
                char *end_ptr = nullptr;
                const double number = std::strtod(buffer, &end_ptr);
                if (end_ptr == nullptr || *end_ptr != '\0' || !std::isfinite(number))
                    return false;
                value.type = Type::Number;
                value.number = number;
            }
        }

        if (name == key) {
            out = value;
            return true;
        }

        skip_space(object, i);
        if (i >= object.size())
            return false;
        if (object[i] == '}')
            return false;
    }
}

inline bool get_bool(std::string_view object, std::string_view key, bool &out) noexcept
{
    Value value;
    if (!find(object, key, value) || value.type != Type::Bool)
        return false;
    out = value.boolean;
    return true;
}

inline bool get_number(std::string_view object, std::string_view key, double &out) noexcept
{
    Value value;
    if (!find(object, key, value) || value.type != Type::Number)
        return false;
    out = value.number;
    return true;
}

inline bool get_string(std::string_view object, std::string_view key,
                       std::string_view &out) noexcept
{
    Value value;
    if (!find(object, key, value) || value.type != Type::String)
        return false;
    out = value.text;
    return true;
}

} // namespace vm::jsonlite
