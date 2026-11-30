#include "TreeEditor.h"

#include <algorithm>
#include <cstdio>
#include <cctype>
#include <cstring>
#include <functional>
#include <filesystem>

#include "../renderer/Renderer.h"
#include "imgui.h"

namespace leggara {

namespace {

/// Rebuilds while a slider is held happen at most this often (s): a type takes a few
/// milliseconds to generate, and placing all trees again a few more.
constexpr double dragInterval = 0.15;

ImU32 kindColor(TreeNodeKind k, bool enabled) {
    ImU32 c;
    switch (k) {
        case TreeNodeKind::Trunk: c = IM_COL32(120, 84, 52, 255); break;
        case TreeNodeKind::Stems: c = IM_COL32(110, 92, 60, 255); break;
        case TreeNodeKind::Branches: c = IM_COL32(150, 104, 50, 255); break;
        case TreeNodeKind::Leaves: c = IM_COL32(64, 128, 58, 255); break;
        case TreeNodeKind::Noise: c = IM_COL32(110, 80, 140, 255); break;
        default: c = IM_COL32(60, 96, 150, 255); break;
    }
    if (!enabled) c = (c & 0x00FFFFFF) | 0x60000000;
    return c;
}

/// A starting point for a new type: a trunk with one level of branches and leaves on them.
TreeGraph defaultGraph(const std::string& name) {
    TreeGraph g;
    g.name = name;
    g.placement.forest = 0.05f;
    int trunk = g.addNode(TreeNodeKind::Trunk, 0);
    int branches = g.addNode(TreeNodeKind::Branches, trunk);
    g.addNode(TreeNodeKind::Leaves, branches);
    return g;
}

/// ImGui::InputText on a std::string (imgui_stdlib isn't built).
bool inputString(const char* label, std::string& s) {
    char buf[128];
    std::snprintf(buf, sizeof buf, "%s", s.c_str());
    if (!ImGui::InputText(label, buf, sizeof buf)) return false;
    s = buf;
    return true;
}

}  // namespace

void TreeEditor::syncFrom(const Renderer& renderer) {
    graphs_ = renderer.treeTypes();
    unsaved_.assign(graphs_.size(), false);
    type_ = std::clamp(type_, 0, std::max(0, int(graphs_.size()) - 1));
    selected_ = graphs_.empty() || graphs_[size_t(type_)].nodes.empty() ? 0 : graphs_[size_t(type_)].nodes[0].id;
    synced_ = true;
}

void TreeEditor::markChanged(bool structural) {
    if (graphs_.empty()) return;
    unsaved_[size_t(type_)] = true;
    // Two different types changed before the last rebuild ran: rebuild them all.
    changedType_ = structural || (dirty_ && changedType_ != type_) ? -1 : type_;
    dirty_ = true;
}

bool TreeEditor::hasPendingChanges(double now) const {
    if (!actions_.empty()) return true;
    if (!dirty_) return false;
    if (editing_ && !live_) return false;
    return !editing_ || now - lastApply_ >= dragInterval;
}

void TreeEditor::apply(Renderer& renderer, double now) {
    if (dirty_) {
        renderer.setTreeTypes(graphs_, changedType_);
        dirty_ = false;
        changedType_ = type_;
        lastApply_ = now;
    }
    for (auto& action : actions_) action(renderer);
    actions_.clear();
}

std::string TreeEditor::newFilePath(const std::string& name) const {
    std::string folder = treeTypeFolder();
    if (folder.empty()) folder = std::string(LEGGARA_PROJECT_DIR) + "/resources/trees";
    std::string stem;
    for (char c : name) {
        if (std::isalnum(static_cast<unsigned char>(c))) stem += char(std::tolower(static_cast<unsigned char>(c)));
        else if (!stem.empty() && stem.back() != '_') stem += '_';
    }
    if (stem.empty()) stem = "tree";
    std::string path = folder + "/" + stem + ".json";
    for (int i = 2; std::filesystem::exists(path); i++) path = folder + "/" + stem + "_" + std::to_string(i) + ".json";
    return path;
}

void TreeEditor::save(int type) {
    TreeGraph& g = graphs_[size_t(type)];
    if (g.file.empty()) g.file = newFilePath(g.name);
    std::error_code ec;
    std::filesystem::create_directories(std::filesystem::path(g.file).parent_path(), ec);
    std::string error;
    if (saveTreeGraph(g, g.file, &error)) {
        unsaved_[size_t(type)] = false;
        status_ = "Saved " + std::filesystem::path(g.file).filename().string();
    } else {
        status_ = "Save failed: " + error;
    }
}

void TreeEditor::draw(Renderer& renderer) {
    if (!open) return;
    if (!synced_) syncFrom(renderer);
    // A slider counts as held until it's released; rebuilds are throttled meanwhile.
    editing_ = ImGui::IsAnyItemActive();

    ImGui::SetNextWindowPos(ImVec2(ImGui::GetIO().DisplaySize.x - 452, 12), ImGuiCond_FirstUseEver);
    ImGui::SetNextWindowSize(ImVec2(440, 760), ImGuiCond_FirstUseEver);
    ImGui::SetNextWindowBgAlpha(0.88f);
    if (!ImGui::Begin("Tree & bush editor", &open)) {
        ImGui::End();
        return;
    }
    if (graphs_.empty()) {
        ImGui::TextWrapped("The engine is drawing the glTF or procedural trees (no types in resources/trees, or "
                           "LEGGARA_TREES is set). Add a type to start.");
        if (ImGui::Button("New type")) {
            graphs_.push_back(defaultGraph("New tree"));
            unsaved_.push_back(true);
            type_ = 0;
            selected_ = graphs_[0].nodes[0].id;
            markChanged(true);
        }
        ImGui::End();
        return;
    }
    drawTypeHeader(renderer);
    if (ImGui::CollapsingHeader("Placement")) drawPlacement();
    ImGui::SeparatorText("Node graph");
    drawGraph();
    ImGui::SeparatorText("Node");
    drawInspector();
    ImGui::End();
}

void TreeEditor::drawTypeHeader(Renderer& renderer) {
    // Type picker.
    ImGui::SetNextItemWidth(200);
    std::string current = graphs_[size_t(type_)].name + (unsaved_[size_t(type_)] ? " *" : "");
    if (ImGui::BeginCombo("Type", current.c_str())) {
        for (size_t t = 0; t < graphs_.size(); t++) {
            std::string label = graphs_[t].name + (unsaved_[t] ? " *" : "") + "##" + std::to_string(t);
            if (ImGui::Selectable(label.c_str(), int(t) == type_)) {
                type_ = int(t);
                selected_ = graphs_[t].nodes.empty() ? 0 : graphs_[t].nodes[0].id;
            }
        }
        ImGui::EndCombo();
    }
    ImGui::SameLine();
    if (ImGui::Button("New")) {
        graphs_.push_back(defaultGraph("New tree"));
        unsaved_.push_back(true);
        type_ = int(graphs_.size()) - 1;
        selected_ = graphs_.back().nodes[0].id;
        markChanged(true);
    }
    ImGui::SetItemTooltip("A new type with a trunk, branches and leaves");
    ImGui::SameLine();
    if (ImGui::Button("Copy")) {
        TreeGraph copy = graphs_[size_t(type_)];
        copy.name += " copy";
        copy.file.clear();
        copy.seed += 1;
        graphs_.push_back(copy);
        unsaved_.push_back(true);
        type_ = int(graphs_.size()) - 1;
        markChanged(true);
    }
    ImGui::SetItemTooltip("Duplicate this type (with the next seed)");
    ImGui::SameLine();
    ImGui::BeginDisabled(graphs_.size() < 2);
    if (ImGui::Button("Delete")) ImGui::OpenPopup("Delete type");
    ImGui::EndDisabled();
    if (ImGui::BeginPopupModal("Delete type", nullptr, ImGuiWindowFlags_AlwaysAutoResize)) {
        const TreeGraph& g = graphs_[size_t(type_)];
        ImGui::Text("Delete \"%s\"?", g.name.c_str());
        if (!g.file.empty()) ImGui::TextDisabled("This also deletes %s", std::filesystem::path(g.file).filename().string().c_str());
        if (ImGui::Button("Delete")) {
            std::error_code ec;
            if (!g.file.empty()) std::filesystem::remove(g.file, ec);
            graphs_.erase(graphs_.begin() + type_);
            unsaved_.erase(unsaved_.begin() + type_);
            type_ = std::max(0, type_ - 1);
            selected_ = graphs_[size_t(type_)].nodes.empty() ? 0 : graphs_[size_t(type_)].nodes[0].id;
            changedType_ = -1;
            dirty_ = true;
            ImGui::CloseCurrentPopup();
        }
        ImGui::SameLine();
        if (ImGui::Button("Cancel")) ImGui::CloseCurrentPopup();
        ImGui::EndPopup();
    }

    TreeGraph& g = graphs_[size_t(type_)];
    ImGui::SetNextItemWidth(200);
    if (inputString("Name", g.name)) markChanged();
    int seed = int(g.seed);
    ImGui::SetNextItemWidth(120);
    if (ImGui::InputInt("Seed", &seed)) {
        g.seed = uint32_t(std::max(seed, 0));
        markChanged();
    }
    ImGui::SameLine();
    if (ImGui::Button("Random")) {
        g.seed = uint32_t(ImGui::GetTime() * 1000.0) % 100000u;
        markChanged();
    }
    if (ImGui::ColorEdit3("Leaves", &g.leafColor.x, ImGuiColorEditFlags_NoInputs)) markChanged();
    ImGui::SameLine();
    if (ImGui::ColorEdit3("Bark", &g.barkColor.x, ImGuiColorEditFlags_NoInputs)) markChanged();

    // Stats of the meshes the renderer has now.
    auto stats = renderer.treeTypeStats();
    if (size_t(type_) < stats.size()) {
        const auto& s = stats[size_t(type_)];
        ImGui::TextDisabled("%.1f m tall · %zu / %zu / %zu triangles · %u placed", s.height, s.triangles[0],
                            s.triangles[1], s.triangles[2], s.placed);
        ImGui::SetItemTooltip("Triangles of the near, middle and far mesh (levels of detail)");
    }

    if (ImGui::Button("Save")) save(type_);
    ImGui::SameLine();
    if (ImGui::Button("Save all"))
        for (size_t t = 0; t < graphs_.size(); t++)
            if (unsaved_[t]) save(int(t));
    ImGui::SameLine();
    ImGui::BeginDisabled(g.file.empty());
    if (ImGui::Button("Revert")) {
        if (auto loaded = loadTreeGraph(g.file)) {
            g = *loaded;
            unsaved_[size_t(type_)] = false;
            selected_ = g.nodes.empty() ? 0 : g.nodes[0].id;
            markChanged();
            unsaved_[size_t(type_)] = false;
            status_ = "Reloaded from file";
        }
    }
    ImGui::EndDisabled();
    ImGui::SameLine();
    ImGui::Checkbox("Live", &live_);
    ImGui::SetItemTooltip("Rebuild while a slider is dragged (else when it's released)");

    // Planting specimens to look at: the camera orbits its target, so a tree planted there is
    // right in the middle of the view.
    int type = type_;
    if (ImGui::Button("Plant at target")) {
        actions_.push_back([type](Renderer& r) {
            std::vector<float4> s = r.specimens();
            s.push_back({r.camera.target.x, r.camera.target.z, float(type), 1});
            r.setSpecimens(s);
        });
    }
    ImGui::SetItemTooltip("Plant one of this type at the point the camera orbits");
    ImGui::SameLine();
    if (ImGui::Button("Lineup")) actions_.push_back([](Renderer& r) { r.plantLineup(); });
    ImGui::SetItemTooltip("One of every type in a row across the view");
    ImGui::SameLine();
    if (ImGui::Button("Clear planted")) actions_.push_back([](Renderer& r) { r.setSpecimens({}); });
    if (!status_.empty()) ImGui::TextDisabled("%s", status_.c_str());
}

void TreeEditor::drawPlacement() {
    TreeGraph& g = graphs_[size_t(type_)];
    TreePlacement& p = g.placement;
    bool changed = false;
    changed |= ImGui::RadioButton("Canopy (trees)", &p.layer, 0);
    ImGui::SameLine();
    changed |= ImGui::RadioButton("Understory (bushes)", &p.layer, 1);
    ImGui::TextDisabled("Chance per candidate spot (canopy: every 4.5 m, understory: every 3 m)");
    const ImGuiSliderFlags log = ImGuiSliderFlags_Logarithmic;
    changed |= ImGui::SliderFloat("Forest", &p.forest, 0, 1, "%.3f", log);
    changed |= ImGui::SliderFloat("Forest edge", &p.edge, 0, 1, "%.3f", log);
    changed |= ImGui::SliderFloat("Meadow", &p.meadow, 0, 1, "%.3f", log);
    changed |= ImGui::SliderFloat("Open ground", &p.open, 0, 0.2f, "%.3f", log);
    changed |= ImGui::DragFloatRange2("Scale", &p.minScale, &p.maxScale, 0.01f, 0.2f, 3.0f, "%.2f");
    changed |= ImGui::SliderFloat("Draw distance", &p.maxDistance, 0, 1000, p.maxDistance > 0 ? "%.0f m" : "unlimited");
    changed |= ImGui::SliderFloat("LOD distance", &p.lodDistance, 10, 200, "%.0f m");
    ImGui::SetItemTooltip("The middle mesh from here, the far one from 3x this distance");
    if (changed) markChanged();
}

void TreeEditor::drawGraph() {
    TreeGraph& g = graphs_[size_t(type_)];
    // Layout: each node in a column by its depth, rows in depth-first order, so the links run
    // left to right from a parent to its children.
    struct Placed { int id; int depth; int row; };
    std::vector<Placed> placed;
    int rows = 0;
    std::function<void(int, int)> visit = [&](int parent, int depth) {
        for (int id : g.children(parent)) {
            placed.push_back({id, depth, rows++});
            visit(id, depth + 1);
        }
    };
    visit(0, 0);

    const float boxW = 96, boxH = 24, colW = 106, rowH = 30;
    // Tall enough for every row plus the horizontal scroll bar (up to a limit; then it scrolls).
    float graphHeight = std::min(300.0f, 14 + rowH * float(std::max(rows, 3)) + ImGui::GetStyle().ScrollbarSize);
    ImGui::BeginChild("graph", ImVec2(0, graphHeight), ImGuiChildFlags_Borders, ImGuiWindowFlags_HorizontalScrollbar);
    ImDrawList* draw = ImGui::GetWindowDrawList();
    ImVec2 origin = ImGui::GetCursorScreenPos();
    auto boxPos = [&](const Placed& p) { return ImVec2(origin.x + 4 + float(p.depth) * colW, origin.y + 4 + float(p.row) * rowH); };
    auto find = [&](int id) -> const Placed* {
        for (const Placed& p : placed)
            if (p.id == id) return &p;
        return nullptr;
    };
    // Links first, under the boxes.
    for (const Placed& p : placed) {
        const TreeNode* n = g.node(p.id);
        const Placed* parent = n ? find(n->parent) : nullptr;
        if (!parent) continue;
        ImVec2 a = boxPos(*parent), b = boxPos(p);
        ImVec2 from(a.x + boxW, a.y + boxH * 0.5f), to(b.x, b.y + boxH * 0.5f);
        draw->AddBezierCubic(from, ImVec2(from.x + 18, from.y), ImVec2(to.x - 18, to.y), to, IM_COL32(200, 200, 200, 140), 1.5f);
    }
    int contextNode = 0;
    for (const Placed& p : placed) {
        TreeNode* n = g.node(p.id);
        if (!n) continue;
        ImVec2 pos = boxPos(p);
        ImGui::SetCursorScreenPos(pos);
        ImGui::PushID(p.id);
        if (ImGui::InvisibleButton("node", ImVec2(boxW, boxH))) selected_ = p.id;
        if (ImGui::BeginPopupContextItem("node menu")) {
            selected_ = p.id;
            contextNode = p.id;
            for (int k = 0; k < treeNodeKinds; k++) {
                auto kind = TreeNodeKind(k);
                if (!treeNodeAllowed(n->kind, kind)) continue;
                std::string label = std::string("Add ") + treeNodeLabel(kind);
                if (ImGui::MenuItem(label.c_str())) {
                    selected_ = g.addNode(kind, p.id);
                    markChanged();
                }
            }
            ImGui::Separator();
            if (ImGui::MenuItem(n->enabled ? "Disable" : "Enable")) {
                n->enabled = !n->enabled;
                markChanged();
            }
            if (ImGui::MenuItem("Delete")) {
                g.removeNode(p.id);
                selected_ = g.nodes.empty() ? 0 : g.nodes[0].id;
                markChanged();
            }
            ImGui::EndPopup();
        }
        bool hovered = ImGui::IsItemHovered();
        ImGui::PopID();
        if (!g.node(p.id)) continue;   // deleted from its menu just now
        ImU32 fill = kindColor(n->kind, n->enabled);
        draw->AddRectFilled(pos, ImVec2(pos.x + boxW, pos.y + boxH), fill, 5);
        if (p.id == selected_ || hovered) {
            ImU32 outline = p.id == selected_ ? IM_COL32(255, 230, 140, 255) : IM_COL32(255, 255, 255, 120);
            draw->AddRect(pos, ImVec2(pos.x + boxW, pos.y + boxH), outline, 5.0f, ImDrawFlags_None, 2.0f);
        }
        std::string label = n->name;
        if (label.size() > 12) label = label.substr(0, 11) + "..";
        draw->AddText(ImVec2(pos.x + 7, pos.y + 4), n->enabled ? IM_COL32_WHITE : IM_COL32(255, 255, 255, 120), label.c_str());
    }
    (void)contextNode;
    // Room for the scroll area.
    ImGui::SetCursorScreenPos(origin);
    int depth = 0;
    for (const Placed& p : placed) depth = std::max(depth, p.depth);
    ImGui::Dummy(ImVec2(8 + float(depth + 1) * colW, 8 + float(rows) * rowH));
    ImGui::EndChild();
    ImGui::PushStyleColor(ImGuiCol_Text, ImGui::GetStyle().Colors[ImGuiCol_TextDisabled]);
    ImGui::TextWrapped("Click a node to edit it; right-click it to add children, switch it off or delete it.");
    ImGui::PopStyleColor();
    ImGui::TextDisabled("Add a root:");
    ImGui::SameLine();
    if (ImGui::SmallButton("Trunk")) {
        selected_ = g.addNode(TreeNodeKind::Trunk, 0);
        markChanged();
    }
    ImGui::SameLine();
    if (ImGui::SmallButton("Stems (bush)")) {
        selected_ = g.addNode(TreeNodeKind::Stems, 0);
        markChanged();
    }
}

void TreeEditor::drawInspector() {
    TreeGraph& g = graphs_[size_t(type_)];
    TreeNode* n = g.node(selected_);
    if (!n) {
        ImGui::TextDisabled("No node selected");
        return;
    }
    ImGui::PushID(n->id);
    ImGui::TextColored(ImGui::ColorConvertU32ToFloat4(kindColor(n->kind, true) | 0xFF000000), "%s", treeNodeLabel(n->kind));
    ImGui::SameLine();
    ImGui::SetNextItemWidth(170);
    if (inputString("##name", n->name)) markChanged();
    ImGui::SameLine();
    if (ImGui::Checkbox("On", &n->enabled)) markChanged();

    // Children this node can take, as buttons (the same as its right-click menu).
    for (int k = 0; k < treeNodeKinds; k++) {
        auto kind = TreeNodeKind(k);
        if (!treeNodeAllowed(n->kind, kind)) continue;
        std::string label = std::string("+ ") + treeNodeLabel(kind);
        if (ImGui::SmallButton(label.c_str())) {
            int id = g.addNode(kind, n->id);
            ImGui::PopID();
            selected_ = id;
            markChanged();
            return;
        }
        ImGui::SameLine();
    }
    if (ImGui::SmallButton("Delete node")) {
        int id = n->id;
        ImGui::PopID();
        g.removeNode(id);
        selected_ = g.nodes.empty() ? 0 : g.nodes[0].id;
        markChanged();
        return;
    }

    const auto& specs = treeParamSpecs(n->kind);
    n->values.resize(specs.size());
    for (size_t i = 0; i < specs.size(); i++) {
        const TreeParamSpec& s = specs[i];
        bool changed;
        ImGui::SetNextItemWidth(220);
        if (s.integer) {
            int v = int(n->values[i]);
            changed = ImGui::SliderInt(s.label, &v, int(s.min), int(s.max));
            if (changed) n->values[i] = float(v);
        } else {
            changed = ImGui::SliderFloat(s.label, &n->values[i], s.min, s.max, "%.3g");
        }
        ImGui::SetItemTooltip("%s", s.help);
        if (changed) markChanged();
    }
    ImGui::PopID();
}

}  // namespace leggara
