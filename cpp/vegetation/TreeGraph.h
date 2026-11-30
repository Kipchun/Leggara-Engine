#pragma once

// Tree and bush types as node graphs (the data the tree generator builds meshes from).
//
// A graph is a hierarchy of nodes, like the generator trees of SpeedTree or Blender's Sapling:
// a root node grows the main stems (one trunk, or many stems from the ground for a bush); each
// Branches node grows new stems along every stem its parent made; Leaves nodes put leaf cards
// along their parent's stems; Noise and Twist nodes change the curves of their parent. So
// "Trunk → Branches → Branches → Leaves" is a tree with two branch levels and leaves on the
// twigs, and a node can have several children (leaves on the branches *and* on the trunk).
//
// Each type is one JSON file in resources/trees (see TreeGraph.cpp for the format); new types
// are added by adding a file, and the editor (app/TreeEditor) saves them back.

#include <cstdint>
#include <optional>
#include <string>
#include <vector>

#include "../sim/Math.h"

namespace leggara {

enum class TreeNodeKind { Trunk, Stems, Branches, Leaves, Noise, Twist };
constexpr int treeNodeKinds = 6;

/// One adjustable number of a node kind (drives the JSON keys, the editor's sliders and the
/// defaults of new nodes).
struct TreeParamSpec {
    const char* key;
    const char* label;
    float min, max, initial;
    bool integer;
    const char* help;
};

const std::vector<TreeParamSpec>& treeParamSpecs(TreeNodeKind kind);
/// JSON name ("trunk", "branches"...) and display name ("Trunk", "Branches"...).
const char* treeNodeKey(TreeNodeKind kind);
const char* treeNodeLabel(TreeNodeKind kind);
std::optional<TreeNodeKind> treeNodeKindFromKey(const std::string& key);
/// Whether `child` may hang below `parent` (nullopt parent: at the root of the graph).
bool treeNodeAllowed(std::optional<TreeNodeKind> parent, TreeNodeKind child);
/// Kinds that make stems (cylinders) other nodes can grow on.
inline bool treeNodeGrowsStems(TreeNodeKind k) {
    return k == TreeNodeKind::Trunk || k == TreeNodeKind::Stems || k == TreeNodeKind::Branches;
}

struct TreeNode {
    int id = 0;
    TreeNodeKind kind = TreeNodeKind::Trunk;
    std::string name;
    int parent = 0;        // id of the parent node, 0 at the root
    bool enabled = true;   // disabled nodes (and everything below them) are skipped
    std::vector<float> values;   // one per treeParamSpecs(kind), in that order

    float get(const char* key) const;
    void set(const char* key, float value);
};

/// Where a type grows in the world. Each number is the chance per placement candidate in that
/// kind of ground (one candidate per 4.5 m cell for the canopy layer, per 3 m for the
/// understory); the types of one layer share the candidates.
struct TreePlacement {
    float forest = 0;   // inside the forests (where the terrain darkens the floor)
    float edge = 0;     // the band around the forests
    float meadow = 0;   // open grassland (the grass rules: not on rock, beach or snow)
    float open = 0;     // any dry, gentle ground below the tree line (lone trees)
    float minScale = 0.85f, maxScale = 1.25f;
    int layer = 0;      // 0: canopy (trees), 1: understory (bushes, between and under the trees)
    /// Beyond this distance (m) the instances shrink away and the type isn't drawn (0: always).
    float maxDistance = 0;
    /// From this distance (m) on the simpler mesh (fewer branches, fewer, larger leaves) is drawn.
    float lodDistance = 70;
};

struct TreeGraph {
    std::string name = "New type";
    std::string file;        // where it was loaded from / is saved to
    uint32_t seed = 1;
    float3 leafColor{0.32f, 0.42f, 0.18f};   // sRGB, multiplied with the leaf atlas
    float3 barkColor{0.38f, 0.31f, 0.25f};   // sRGB, multiplied with the bark atlas
    TreePlacement placement;
    std::vector<TreeNode> nodes;

    TreeNode* node(int id);
    const TreeNode* node(int id) const;
    std::vector<int> children(int id) const;   // in file order
    int nextId() const;
    /// A node of `kind` with default values below `parent` (0: root). Returns its id.
    int addNode(TreeNodeKind kind, int parent);
    /// Removes a node and everything below it.
    void removeNode(int id);
};

/// Reads one type from JSON. Unknown keys are ignored and missing ones take the defaults, so
/// older files keep working when parameters are added.
std::optional<TreeGraph> loadTreeGraph(const std::string& path, std::string* error = nullptr);
bool saveTreeGraph(const TreeGraph& graph, const std::string& path, std::string* error = nullptr);
/// Every `*.json` in resources/trees, sorted by file name (the order is the type index).
std::vector<TreeGraph> loadTreeTypes();
/// The folder the types are in (empty if there is none).
std::string treeTypeFolder();

}  // namespace leggara
