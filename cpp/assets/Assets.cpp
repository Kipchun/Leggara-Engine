#include "Assets.h"

#include <filesystem>

namespace leggara {

std::string findResource(const std::string& relative) {
    namespace fs = std::filesystem;
    for (const fs::path& base : {fs::current_path(), fs::path(LEGGARA_PROJECT_DIR)}) {
        std::error_code error;
        if (fs::exists(base / relative, error)) return (base / relative).string();
    }
    return {};
}

}  // namespace leggara
