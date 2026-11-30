#pragma once

// The tree and bush editor: an ImGui window over the engine for designing the tree types
// (vegetation/TreeGraph.h). Pick a type, edit its node graph (add, remove and select nodes in
// the graph view, change their parameters with sliders), its colors and where it grows; the
// meshes are rebuilt and the types placed again as you edit, and Save writes the JSON file in
// resources/trees.
//
// Edits change GPU buffers the frames use, so they're queued and applied by `apply` between
// frames, after the window app has waited for the GPU (see main.cpp).

#include <functional>
#include <string>
#include <vector>

#include "../vegetation/TreeGraph.h"

namespace leggara {

class Renderer;

class TreeEditor {
public:
    bool open = false;

    /// Draws the window (when open). Call inside the ImGui frame.
    void draw(Renderer& renderer);
    /// Whether there is something to apply now (edits are applied at most every ~0.15 s while
    /// a slider is being dragged, at once when it's released).
    bool hasPendingChanges(double now) const;
    /// Applies the queued changes. Only while no frame is in flight.
    void apply(Renderer& renderer, double now);

private:
    void syncFrom(const Renderer& renderer);
    void drawTypeHeader(Renderer& renderer);
    void drawPlacement();
    void drawGraph();
    void drawInspector();
    void markChanged(bool structural = false);
    void save(int type);
    std::string newFilePath(const std::string& name) const;

    std::vector<TreeGraph> graphs_;
    std::vector<bool> unsaved_;
    bool synced_ = false;
    int type_ = 0;
    int selected_ = 0;   // node id
    /// A rebuild is due: of type `changedType_` only, or of all (-1) after adding or removing types.
    bool dirty_ = false;
    int changedType_ = -1;
    bool editing_ = false;   // a slider is held: throttle the rebuilds
    double lastApply_ = 0;
    bool live_ = true;
    std::vector<std::function<void(Renderer&)>> actions_;
    std::string status_;
};

}  // namespace leggara
