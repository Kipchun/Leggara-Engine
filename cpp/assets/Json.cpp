#include "Json.h"

#include <cmath>
#include <cstdio>
#include <cstdlib>

namespace leggara::json {

const Value* Value::find(const std::string& key) const {
    if (type != Type::Object) return nullptr;
    for (const auto& [k, v] : object)
        if (k == key) return &v;
    return nullptr;
}

double Value::numberOr(const std::string& key, double fallback) const {
    const Value* v = find(key);
    return v && v->isNumber() ? v->number : fallback;
}

std::string Value::stringOr(const std::string& key, const std::string& fallback) const {
    const Value* v = find(key);
    return v && v->isString() ? v->string : fallback;
}

Value& Value::set(const std::string& key, Value value) {
    type = Type::Object;
    for (auto& [k, v] : object)
        if (k == key) return v = std::move(value);
    object.emplace_back(key, std::move(value));
    return object.back().second;
}

namespace {

struct Parser {
    const std::string& s;
    size_t i = 0;
    std::string error;

    int line() const {
        int n = 1;
        for (size_t k = 0; k < i && k < s.size(); k++) n += s[k] == '\n';
        return n;
    }
    bool fail(const char* what) {
        if (error.empty()) error = std::string(what) + " (line " + std::to_string(line()) + ")";
        return false;
    }
    void skip() {
        while (i < s.size()) {
            char c = s[i];
            if (c == ' ' || c == '\t' || c == '\n' || c == '\r') i++;
            else break;
        }
    }
    bool literal(const char* word) {
        size_t n = std::char_traits<char>::length(word);
        if (s.compare(i, n, word) != 0) return false;
        i += n;
        return true;
    }
    bool parseString(std::string& out) {
        if (s[i] != '"') return fail("expected a string");
        i++;
        while (i < s.size() && s[i] != '"') {
            char c = s[i++];
            if (c != '\\') {
                out += c;
                continue;
            }
            if (i >= s.size()) break;
            char e = s[i++];
            switch (e) {
                case 'n': out += '\n'; break;
                case 't': out += '\t'; break;
                case 'r': out += '\r'; break;
                case 'b': out += '\b'; break;
                case 'f': out += '\f'; break;
                case 'u': {
                    // Basic multilingual plane only, written as UTF-8 (names may hold accents).
                    if (i + 4 > s.size()) return fail("bad \\u escape");
                    unsigned code = unsigned(std::strtoul(s.substr(i, 4).c_str(), nullptr, 16));
                    i += 4;
                    if (code < 0x80) {
                        out += char(code);
                    } else if (code < 0x800) {
                        out += char(0xC0 | (code >> 6));
                        out += char(0x80 | (code & 0x3F));
                    } else {
                        out += char(0xE0 | (code >> 12));
                        out += char(0x80 | ((code >> 6) & 0x3F));
                        out += char(0x80 | (code & 0x3F));
                    }
                    break;
                }
                default: out += e; break;   // \" \\ \/
            }
        }
        if (i >= s.size()) return fail("unterminated string");
        i++;
        return true;
    }
    bool parseValue(Value& v, int depth) {
        if (depth > 64) return fail("nested too deeply");
        skip();
        if (i >= s.size()) return fail("unexpected end");
        char c = s[i];
        if (c == '{') {
            v.type = Value::Type::Object;
            i++;
            skip();
            if (i < s.size() && s[i] == '}') { i++; return true; }
            while (true) {
                skip();
                std::string key;
                if (i >= s.size() || !parseString(key)) return fail("expected a key");
                skip();
                if (i >= s.size() || s[i] != ':') return fail("expected ':'");
                i++;
                Value member;
                if (!parseValue(member, depth + 1)) return false;
                v.object.emplace_back(std::move(key), std::move(member));
                skip();
                if (i < s.size() && s[i] == ',') { i++; continue; }
                if (i < s.size() && s[i] == '}') { i++; return true; }
                return fail("expected ',' or '}'");
            }
        }
        if (c == '[') {
            v.type = Value::Type::Array;
            i++;
            skip();
            if (i < s.size() && s[i] == ']') { i++; return true; }
            while (true) {
                Value item;
                if (!parseValue(item, depth + 1)) return false;
                v.array.push_back(std::move(item));
                skip();
                if (i < s.size() && s[i] == ',') { i++; continue; }
                if (i < s.size() && s[i] == ']') { i++; return true; }
                return fail("expected ',' or ']'");
            }
        }
        if (c == '"') {
            v.type = Value::Type::String;
            return parseString(v.string);
        }
        if (literal("true")) { v = Value::makeBool(true); return true; }
        if (literal("false")) { v = Value::makeBool(false); return true; }
        if (literal("null")) { v = Value(); return true; }
        // Number: strtod accepts a superset of JSON numbers, which is fine for our own files.
        const char* start = s.c_str() + i;
        char* end = nullptr;
        double n = std::strtod(start, &end);
        if (end == start) return fail("unexpected character");
        i += size_t(end - start);
        v = Value::makeNumber(n);
        return true;
    }
};

void writeString(std::string& out, const std::string& s) {
    out += '"';
    for (char c : s) {
        switch (c) {
            case '"': out += "\\\""; break;
            case '\\': out += "\\\\"; break;
            case '\n': out += "\\n"; break;
            case '\t': out += "\\t"; break;
            default: out += c; break;
        }
    }
    out += '"';
}

void writeNumber(std::string& out, double n) {
    if (!std::isfinite(n)) n = 0;
    char buf[32];
    // Whole numbers without a decimal point; others with up to 4 decimals (slider precision),
    // trailing zeros removed, so saved files stay readable and diff cleanly.
    if (n == std::floor(n) && std::fabs(n) < 1e9) {
        std::snprintf(buf, sizeof buf, "%.0f", n);
    } else {
        std::snprintf(buf, sizeof buf, "%.4f", n);
        std::string t = buf;
        while (!t.empty() && t.back() == '0') t.pop_back();
        if (!t.empty() && t.back() == '.') t.pop_back();
        if (t == "-0") t = "0";
        out += t;
        return;
    }
    out += buf;
}

void writeValue(std::string& out, const Value& v, int indent) {
    std::string pad(size_t(indent + 2), ' '), closePad(size_t(indent), ' ');
    switch (v.type) {
        case Value::Type::Null: out += "null"; break;
        case Value::Type::Bool: out += v.boolean ? "true" : "false"; break;
        case Value::Type::Number: writeNumber(out, v.number); break;
        case Value::Type::String: writeString(out, v.string); break;
        case Value::Type::Array: {
            bool flat = true;
            for (const Value& item : v.array) flat = flat && item.isNumber();
            if (v.array.empty()) { out += "[]"; break; }
            if (flat) {
                out += '[';
                for (size_t k = 0; k < v.array.size(); k++) {
                    if (k) out += ", ";
                    writeNumber(out, v.array[k].number);
                }
                out += ']';
                break;
            }
            out += "[\n";
            for (size_t k = 0; k < v.array.size(); k++) {
                out += pad;
                writeValue(out, v.array[k], indent + 2);
                out += k + 1 < v.array.size() ? ",\n" : "\n";
            }
            out += closePad + "]";
            break;
        }
        case Value::Type::Object: {
            if (v.object.empty()) { out += "{}"; break; }
            out += "{\n";
            for (size_t k = 0; k < v.object.size(); k++) {
                out += pad;
                writeString(out, v.object[k].first);
                out += ": ";
                writeValue(out, v.object[k].second, indent + 2);
                out += k + 1 < v.object.size() ? ",\n" : "\n";
            }
            out += closePad + "}";
            break;
        }
    }
}

}  // namespace

std::optional<Value> parse(const std::string& text, std::string* error) {
    Parser p{text};
    Value v;
    bool ok = p.parseValue(v, 0);
    if (ok) {
        p.skip();
        if (p.i != text.size()) ok = p.fail("trailing characters");
    }
    if (!ok) {
        if (error) *error = p.error;
        return std::nullopt;
    }
    return v;
}

std::string write(const Value& value) {
    std::string out;
    writeValue(out, value, 0);
    out += '\n';
    return out;
}

}  // namespace leggara::json
