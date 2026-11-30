#pragma once

// A small JSON reader and writer for the engine's own data files (tree types in resources/trees).
// Only what those files need: objects, arrays, numbers, strings, booleans and null. Object keys
// keep their order, so a file saved by the editor reads in the same order as it was written.

#include <optional>
#include <string>
#include <utility>
#include <vector>

namespace leggara::json {

struct Value {
    enum class Type { Null, Bool, Number, String, Array, Object };
    Type type = Type::Null;
    bool boolean = false;
    double number = 0;
    std::string string;
    std::vector<Value> array;
    std::vector<std::pair<std::string, Value>> object;

    static Value makeNumber(double n) { Value v; v.type = Type::Number; v.number = n; return v; }
    static Value makeString(std::string s) { Value v; v.type = Type::String; v.string = std::move(s); return v; }
    static Value makeBool(bool b) { Value v; v.type = Type::Bool; v.boolean = b; return v; }
    static Value makeArray() { Value v; v.type = Type::Array; return v; }
    static Value makeObject() { Value v; v.type = Type::Object; return v; }

    bool isNumber() const { return type == Type::Number; }
    bool isString() const { return type == Type::String; }
    bool isArray() const { return type == Type::Array; }
    bool isObject() const { return type == Type::Object; }

    /// The member called `key` of an object (nullptr if missing or not an object).
    const Value* find(const std::string& key) const;
    /// Member as a number or string, or `fallback` when it's missing or of another type.
    double numberOr(const std::string& key, double fallback) const;
    std::string stringOr(const std::string& key, const std::string& fallback) const;

    /// Adds (or replaces) an object member.
    Value& set(const std::string& key, Value value);
    Value& push(Value value) { array.push_back(std::move(value)); return array.back(); }
};

/// Parses a whole document. On failure returns nothing and describes the problem in `error`
/// (with the line number).
std::optional<Value> parse(const std::string& text, std::string* error = nullptr);

/// Writes indented JSON. Arrays of plain numbers stay on one line (colors, vectors).
std::string write(const Value& value);

}  // namespace leggara::json
