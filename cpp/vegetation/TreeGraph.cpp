#include "TreeGraph.h"

#include <algorithm>
#include <cstdio>
#include <filesystem>
#include <fstream>
#include <sstream>
#include <string_view>

#include "../assets/Assets.h"
#include "../assets/Json.h"

namespace leggara {

// The file format, for example (resources/trees/*.json):
//
//   {
//     "name": "Oak",
//     "seed": 7,
//     "leafColor": [0.33, 0.42, 0.17],
//     "barkColor": [0.40, 0.33, 0.27],
//     "placement": {"layer": 0, "forest": 0.3, "edge": 0.1, "meadow": 0, "open": 0.01, ...},
//     "nodes": [
//       {"id": 1, "kind": "trunk", "name": "Trunk", "parent": 0, "params": {"height": 9, ...}},
//       {"id": 2, "kind": "branches", "name": "Limbs", "parent": 1, "params": {...}},
//       ...
//     ]
//   }
//
// Parameters are stored by key, so a file only needs the ones that differ from the defaults.

namespace {

using K = TreeNodeKind;

const std::vector<TreeParamSpec> trunkSpecs = {
    {"height", "Height (m)", 1, 30, 9, false, "Length of the trunk"},
    {"radius", "Base radius (m)", 0.02f, 1.2f, 0.3f, false, "Radius at the foot (before the flare)"},
    {"taper", "Tip radius", 0, 1, 0.15f, false, "Radius at the top, as a fraction of the base"},
    {"flare", "Root flare", 0, 2, 0.5f, false, "Extra thickness at the foot (roots)"},
    {"lean", "Lean (deg)", 0, 30, 3, false, "How far the trunk leans from vertical"},
    {"gravity", "Gravity", -1, 2, 0, false, "Bend downwards (>0) or upwards (<0) along the length"},
    {"segments", "Segments", 2, 24, 10, true, "Rings along the length"},
    {"sides", "Sides", 3, 16, 8, true, "Vertices around"},
    {"bark", "Bark style", 0, 3, 0, true, "0 furrowed, 1 birch, 2 plated, 3 smooth"},
};

const std::vector<TreeParamSpec> stemsSpecs = {
    {"count", "Stems", 1, 60, 12, true, "Stems growing from the ground"},
    {"height", "Height (m)", 0.2f, 10, 1.8f, false, "Length of a stem"},
    {"heightVariation", "Height variation", 0, 1, 0.35f, false, "Random spread of the stem lengths"},
    {"spread", "Spread (deg)", 0, 85, 35, false, "Largest angle from vertical"},
    {"footprint", "Footprint (m)", 0, 3, 0.3f, false, "Radius of the patch the stems start in"},
    {"radius", "Radius (m)", 0.005f, 0.3f, 0.03f, false, "Radius at the foot"},
    {"taper", "Tip radius", 0, 1, 0.25f, false, "Radius at the tip, as a fraction of the base"},
    {"curve", "Arch", -1, 2, 0.4f, false, "Arching outwards along the length (<0: inwards)"},
    {"segments", "Segments", 2, 16, 6, true, "Rings along the length"},
    {"sides", "Sides", 3, 12, 4, true, "Vertices around"},
    {"bark", "Bark style", 0, 3, 3, true, "0 furrowed, 1 birch, 2 plated, 3 smooth"},
};

const std::vector<TreeParamSpec> branchSpecs = {
    {"count", "Count", 1, 80, 12, true, "Branches per parent stem"},
    {"start", "Start", 0, 1, 0.3f, false, "Where along the parent they begin (0 base, 1 tip)"},
    {"end", "End", 0, 1, 0.95f, false, "Where along the parent they end"},
    {"whorl", "Per whorl", 1, 8, 1, true, "Branches at the same height (conifers grow whorls of 4-6)"},
    {"rotation", "Rotation (deg)", 0, 360, 137.5f, false, "Turn between successive whorls (137.5 = golden angle)"},
    {"angle", "Angle (deg)", 0, 150, 50, false, "Angle from the parent stem"},
    {"angleVariation", "Angle variation", 0, 45, 10, false, "Random change of the angle (deg)"},
    {"angleFalloff", "Angle falloff", -1, 1, 0, false, "Steeper (<0) or flatter (>0) towards the parent's tip"},
    {"length", "Length", 0.02f, 1.5f, 0.45f, false, "Length as a fraction of the parent's length"},
    {"profile", "Crown profile", 0, 5, 1, true, "0 conical, 1 spherical, 2 hemispherical, 3 cylindrical, 4 flame, 5 inverse cone"},
    {"radius", "Radius", 0.05f, 1, 0.55f, false, "Radius as a fraction of the parent's at the joint"},
    {"taper", "Tip radius", 0, 1, 0.1f, false, "Radius at the tip, as a fraction of the base"},
    {"gravity", "Gravity", -1, 3, 0.4f, false, "Droop under their own weight"},
    {"upward", "Upward", 0, 3, 0, false, "Turn towards the sky (phototropism)"},
    {"randomness", "Randomness", 0, 1, 0.3f, false, "Random length, angle and wobble"},
    {"segments", "Segments", 2, 16, 5, true, "Rings along the length"},
    {"sides", "Sides", 3, 12, 5, true, "Vertices around (thin branches use fewer)"},
};

const std::vector<TreeParamSpec> leafSpecs = {
    {"count", "Count", 0, 200, 16, true, "Leaf cards per parent stem"},
    {"start", "Start", 0, 1, 0.3f, false, "Where along the parent they begin"},
    {"end", "End", 0, 1, 1, false, "Where along the parent they end"},
    {"size", "Size (m)", 0.05f, 3, 0.5f, false, "Card length"},
    {"sizeVariation", "Size variation", 0, 1, 0.3f, false, "Random spread of the sizes"},
    {"style", "Leaf style", 0, 5, 0, true, "0 broadleaf, 1 needles, 2 small round, 3 dense shrub, 4 willow, 5 maple"},
    {"angle", "Angle (deg)", 0, 120, 50, false, "Angle from the parent stem"},
    {"facing", "Face the sky", 0, 1, 0.4f, false, "0: random orientation, 1: cards turned up to the light"},
    {"cross", "Cards", 1, 3, 1, true, "Crossed cards per leaf (more: fuller from every side)"},
    {"tipCluster", "Tip cluster", 0, 1, 0.2f, false, "Share of the cards gathered at the parent's tip"},
};

const std::vector<TreeParamSpec> noiseSpecs = {
    {"amplitude", "Amplitude", 0, 0.5f, 0.06f, false, "Displacement as a fraction of the stem length"},
    {"frequency", "Frequency", 0.3f, 8, 2, false, "Waves along a stem"},
};

const std::vector<TreeParamSpec> twistSpecs = {
    {"angle", "Twist (deg)", -720, 720, 90, false, "Rotation of the bend around the stem's start direction"},
};

const std::vector<TreeParamSpec>* specTable[treeNodeKinds] = {&trunkSpecs, &stemsSpecs, &branchSpecs,
                                                               &leafSpecs,  &noiseSpecs, &twistSpecs};
const char* keys[treeNodeKinds] = {"trunk", "stems", "branches", "leaves", "noise", "twist"};
const char* labels[treeNodeKinds] = {"Trunk", "Stems", "Branches", "Leaves", "Noise", "Twist"};

json::Value colorValue(float3 c) {
    json::Value a = json::Value::makeArray();
    a.push(json::Value::makeNumber(c.x));
    a.push(json::Value::makeNumber(c.y));
    a.push(json::Value::makeNumber(c.z));
    return a;
}

float3 readColor(const json::Value& v, const char* key, float3 fallback) {
    const json::Value* a = v.find(key);
    if (!a || !a->isArray() || a->array.size() < 3) return fallback;
    return {float(a->array[0].number), float(a->array[1].number), float(a->array[2].number)};
}

}  // namespace

const std::vector<TreeParamSpec>& treeParamSpecs(TreeNodeKind kind) { return *specTable[int(kind)]; }
const char* treeNodeKey(TreeNodeKind kind) { return keys[int(kind)]; }
const char* treeNodeLabel(TreeNodeKind kind) { return labels[int(kind)]; }

std::optional<TreeNodeKind> treeNodeKindFromKey(const std::string& key) {
    for (int k = 0; k < treeNodeKinds; k++)
        if (key == keys[k]) return TreeNodeKind(k);
    return std::nullopt;
}

bool treeNodeAllowed(std::optional<TreeNodeKind> parent, TreeNodeKind child) {
    if (!parent) return child == K::Trunk || child == K::Stems;
    if (!treeNodeGrowsStems(*parent)) return false;   // nothing grows on leaves or modifiers
    return child == K::Branches || child == K::Leaves || child == K::Noise || child == K::Twist;
}

float TreeNode::get(const char* key) const {
    const auto& specs = treeParamSpecs(kind);
    for (size_t i = 0; i < specs.size(); i++)
        if (std::string_view(specs[i].key) == key) return i < values.size() ? values[i] : specs[i].initial;
    return 0;
}

void TreeNode::set(const char* key, float value) {
    const auto& specs = treeParamSpecs(kind);
    values.resize(specs.size());
    for (size_t i = 0; i < specs.size(); i++)
        if (std::string_view(specs[i].key) == key) values[i] = value;
}

TreeNode* TreeGraph::node(int id) {
    for (TreeNode& n : nodes)
        if (n.id == id) return &n;
    return nullptr;
}

const TreeNode* TreeGraph::node(int id) const {
    for (const TreeNode& n : nodes)
        if (n.id == id) return &n;
    return nullptr;
}

std::vector<int> TreeGraph::children(int id) const {
    std::vector<int> out;
    for (const TreeNode& n : nodes)
        if (n.parent == id) out.push_back(n.id);
    return out;
}

int TreeGraph::nextId() const {
    int id = 0;
    for (const TreeNode& n : nodes) id = std::max(id, n.id);
    return id + 1;
}

int TreeGraph::addNode(TreeNodeKind kind, int parent) {
    TreeNode n;
    n.id = nextId();
    n.kind = kind;
    n.name = treeNodeLabel(kind);
    n.parent = parent;
    for (const TreeParamSpec& s : treeParamSpecs(kind)) n.values.push_back(s.initial);
    nodes.push_back(n);
    return n.id;
}

void TreeGraph::removeNode(int id) {
    for (int child : children(id)) removeNode(child);
    nodes.erase(std::remove_if(nodes.begin(), nodes.end(), [id](const TreeNode& n) { return n.id == id; }), nodes.end());
}

std::optional<TreeGraph> loadTreeGraph(const std::string& path, std::string* error) {
    std::ifstream in(path, std::ios::binary);
    if (!in) {
        if (error) *error = "cannot open " + path;
        return std::nullopt;
    }
    std::stringstream ss;
    ss << in.rdbuf();
    std::string parseError;
    auto doc = json::parse(ss.str(), &parseError);
    if (!doc || !doc->isObject()) {
        if (error) *error = path + ": " + (parseError.empty() ? "not a JSON object" : parseError);
        return std::nullopt;
    }
    TreeGraph g;
    g.file = path;
    g.name = doc->stringOr("name", std::filesystem::path(path).stem().string());
    g.seed = uint32_t(doc->numberOr("seed", 1));
    g.leafColor = readColor(*doc, "leafColor", g.leafColor);
    g.barkColor = readColor(*doc, "barkColor", g.barkColor);
    if (const json::Value* p = doc->find("placement")) {
        TreePlacement& pl = g.placement;
        pl.layer = int(p->numberOr("layer", pl.layer));
        pl.forest = float(p->numberOr("forest", pl.forest));
        pl.edge = float(p->numberOr("edge", pl.edge));
        pl.meadow = float(p->numberOr("meadow", pl.meadow));
        pl.open = float(p->numberOr("open", pl.open));
        pl.minScale = float(p->numberOr("minScale", pl.minScale));
        pl.maxScale = float(p->numberOr("maxScale", pl.maxScale));
        pl.maxDistance = float(p->numberOr("maxDistance", pl.maxDistance));
        pl.lodDistance = float(p->numberOr("lodDistance", pl.lodDistance));
    }
    if (const json::Value* nodes = doc->find("nodes"); nodes && nodes->isArray()) {
        for (const json::Value& nv : nodes->array) {
            auto kind = treeNodeKindFromKey(nv.stringOr("kind", ""));
            if (!kind) {
                std::printf("%s: skipping a node of unknown kind \"%s\"\n", path.c_str(), nv.stringOr("kind", "").c_str());
                continue;
            }
            TreeNode n;
            n.kind = *kind;
            n.id = int(nv.numberOr("id", g.nextId()));
            n.parent = int(nv.numberOr("parent", 0));
            n.name = nv.stringOr("name", treeNodeLabel(*kind));
            if (const json::Value* e = nv.find("enabled"); e && e->type == json::Value::Type::Bool) n.enabled = e->boolean;
            const json::Value* params = nv.find("params");
            for (const TreeParamSpec& s : treeParamSpecs(*kind)) {
                float v = params ? float(params->numberOr(s.key, s.initial)) : s.initial;
                n.values.push_back(std::clamp(v, s.min, s.max));
            }
            g.nodes.push_back(n);
        }
    }
    // Drop nodes whose parent is missing or can't carry them, so a hand-edited file can't break
    // the generator (it would otherwise silently ignore them anyway).
    bool changed = true;
    while (changed) {
        changed = false;
        for (size_t i = 0; i < g.nodes.size(); i++) {
            const TreeNode& n = g.nodes[i];
            const TreeNode* p = n.parent ? g.node(n.parent) : nullptr;
            bool ok = treeNodeAllowed(p ? std::optional<TreeNodeKind>(p->kind) : std::nullopt, n.kind) &&
                      (n.parent == 0 || p);
            if (!ok) {
                std::printf("%s: dropping node %d (%s): it can't go there\n", path.c_str(), n.id, n.name.c_str());
                g.nodes.erase(g.nodes.begin() + long(i));
                changed = true;
                break;
            }
        }
    }
    return g;
}

bool saveTreeGraph(const TreeGraph& g, const std::string& path, std::string* error) {
    using json::Value;
    Value doc = Value::makeObject();
    doc.set("name", Value::makeString(g.name));
    doc.set("seed", Value::makeNumber(g.seed));
    doc.set("leafColor", colorValue(g.leafColor));
    doc.set("barkColor", colorValue(g.barkColor));
    Value p = Value::makeObject();
    const TreePlacement& pl = g.placement;
    p.set("layer", Value::makeNumber(pl.layer));
    p.set("forest", Value::makeNumber(pl.forest));
    p.set("edge", Value::makeNumber(pl.edge));
    p.set("meadow", Value::makeNumber(pl.meadow));
    p.set("open", Value::makeNumber(pl.open));
    p.set("minScale", Value::makeNumber(pl.minScale));
    p.set("maxScale", Value::makeNumber(pl.maxScale));
    p.set("maxDistance", Value::makeNumber(pl.maxDistance));
    p.set("lodDistance", Value::makeNumber(pl.lodDistance));
    doc.set("placement", p);
    Value nodes = Value::makeArray();
    for (const TreeNode& n : g.nodes) {
        Value nv = Value::makeObject();
        nv.set("id", Value::makeNumber(n.id));
        nv.set("kind", Value::makeString(treeNodeKey(n.kind)));
        nv.set("name", Value::makeString(n.name));
        nv.set("parent", Value::makeNumber(n.parent));
        if (!n.enabled) nv.set("enabled", Value::makeBool(false));
        Value params = Value::makeObject();
        const auto& specs = treeParamSpecs(n.kind);
        for (size_t i = 0; i < specs.size(); i++)
            params.set(specs[i].key, Value::makeNumber(i < n.values.size() ? n.values[i] : specs[i].initial));
        nv.set("params", params);
        nodes.push(nv);
    }
    doc.set("nodes", nodes);

    std::ofstream out(path, std::ios::binary | std::ios::trunc);
    if (!out) {
        if (error) *error = "cannot write " + path;
        return false;
    }
    out << json::write(doc);
    return bool(out);
}

std::string treeTypeFolder() { return findResource("resources/trees"); }

std::vector<TreeGraph> loadTreeTypes() {
    std::vector<TreeGraph> types;
    std::string folder = treeTypeFolder();
    if (folder.empty()) return types;
    std::vector<std::filesystem::path> files;
    std::error_code ec;
    for (const auto& entry : std::filesystem::directory_iterator(folder, ec))
        if (entry.path().extension() == ".json") files.push_back(entry.path());
    std::sort(files.begin(), files.end());
    for (const auto& f : files) {
        std::string error;
        if (auto g = loadTreeGraph(f.string(), &error)) types.push_back(std::move(*g));
        else std::printf("Tree type not loaded: %s\n", error.c_str());
    }
    return types;
}

}  // namespace leggara
