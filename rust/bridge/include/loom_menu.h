#ifndef LOOM_MENU_H
#define LOOM_MENU_H
#include "loom_scroll.h"

typedef struct {
    bool hover, consumeOutside, blocksParent, windowKeyboard, inMenu, sidePanel, parentEvent, routed, expanded, inExpanded, top;
    double moved, held;
    bool hoverKnown, hoverInside;
} LoomMenuContext;
typedef struct { double wake; uint32_t action; bool swallow, interacted, consumeToken; } LoomMenuRoute;
typedef struct { double width, height; bool scrolls; } LoomMenuDimensions;
typedef struct { uint64_t state; double time; intptr_t selected, hovered, parent; bool submenus, rtl, command, repeated, shortcut, enter; } LoomMenuKey;
typedef struct { LoomBridgeAnswer state; intptr_t row; uint8_t code; } LoomMenuAction;
LoomMenuAction loom_menu_press(LoomMenuKey key, const uint8_t *_Nonnull text, size_t size, const uint32_t *_Nonnull lengths, size_t count);
LoomMenuRoute loom_menu_route(uint64_t stack, uint32_t event, LoomMenuContext context, bool interacted);
uint32_t loom_menu_monitor(bool same, bool drag, bool up);
uint32_t loom_menu_activate(uint8_t flags, bool mouse);
LoomMenuDimensions loom_menu_size(double width, double height, double minWidth, double maxHeight, double screenWidth, double screenHeight, const double *_Nonnull limits, size_t count);
typedef struct { LoomControlRect frame; double width, gray, alpha, radius; } LoomMenuEdge;
typedef struct { LoomControlRect shape, backdrop, effect, host, content, hits; LoomMenuEdge rim, hairline; double ground; } LoomMenuPanelLayout;
LoomMenuPanelLayout loom_menu_layout(LoomControlRect bounds, LoomControlRect body, LoomControlRect collapsed, double radius, bool glass, bool hosts, bool dark);
double loom_menu_fit(double at, double length, double limit, double margin);
typedef struct {
    LoomControlRect shown, row, button, source, parent, owner, screen;
    double x, y, pointerX, pointerY, width, height, rowWidth, rowHeight, panelWidth, panelHeight, stripWidth, stripHeight, extra;
    intptr_t event;
    bool numbered, bottom, stays, inside, full, rtl, outer;
} LoomMenuPlace;
typedef struct { LoomControlRect frame, panel, strip; double x, y, panelX, panelY, cursorX, cursorY; } LoomMenuPlaced;
LoomMenuPlaced loom_menu_place(LoomMenuPlace place);
double loom_menu_width(double screen, double minimum);

typedef struct { double fraction, scale, opacity, radius; } LoomBubbleFrame;
typedef struct { LoomControlRect shape; double width, height, x, y, anchorX, anchorY, scale, radius, seconds; bool flipped, glass, strip; } LoomMenuGrowth;
typedef struct { double fraction, x, y, scale, opacity, radius, outer; LoomControlRect rect; double fadeStart, fadeEnd; } LoomMenuFrame;
typedef struct { size_t count; double seconds, band; bool unfolds, morphs; } LoomMenuGrown;
LoomMenuGrown loom_menu_reveal(LoomMenuGrowth growth, const uint8_t *_Nonnull reveal, size_t size, LoomMenuFrame *_Nonnull frames, size_t room);
typedef struct { intptr_t hovered, highlighted; bool stop; } LoomHitRow;
LoomHitRow loom_menu_rows(uint64_t page, const uint8_t *_Nonnull rows, size_t count, double x, double y, bool highlight);
intptr_t loom_menu_match(const uint8_t *_Nonnull rows, size_t count, uint8_t kind, intptr_t selected, bool repeated, bool plain);
LoomBubbleFrame loom_menu_pose(double opened, double closed, double time, bool still, double radius, double width, double height);
size_t loom_menu_title(size_t length, bool remove);
bool loom_menu_return(bool down, uint16_t key);
uint8_t loom_menu_command(uint32_t first, size_t length, uint16_t key, bool command);
bool loom_menu_purify(const uint8_t *_Nonnull rows, size_t count, uint8_t *_Nonnull kept);
typedef struct { double value, middle; bool valid; } LoomMenuSliderBounds;
LoomMenuSliderBounds loom_menu_slider(double low, double high, double value, bool hasMid, double mid);
double loom_menu_tile_size(double size);
bool loom_menu_element_opens(bool hasMenu, bool disabled);
intptr_t loom_menu_segment(double x, const LoomControlRect *_Nonnull frames, size_t count);
LoomControlRect loom_menu_point(LoomControlRect frame, bool hasLocal, double lx, double ly);
typedef struct { size_t start, end; } LoomMenuSpan;
LoomMenuSpan loom_menu_typed(const uint8_t *_Nonnull text, size_t count);
typedef struct { uint64_t id, source; uint32_t title, searchable, equivalent; uint8_t flags; } LoomMenuRowText;
typedef struct { LoomBridgeAnswer stack; uint64_t revision, load; intptr_t selected, hovered, dismiss, childParent, present, level; double wake; intptr_t row; uint8_t action; bool selects, reveals, hovers, cleared, opens; } LoomMenuStep;
typedef struct { uint64_t page; double x, y, screenX, screenY; LoomControlRect submenu; bool handles, rested; } LoomMenuPointerEvent;
typedef struct { uint64_t page; double x, y; bool inside; } LoomMenuPointerSpot;
typedef struct { double time; uint32_t name, characters, prefix; bool rtl, withCommand, repeated, shortcut, enter; } LoomMenuStroke;
typedef struct { uint64_t request; intptr_t under; bool nonempty, sameSource, hasSource; } LoomMenuArrival;
LoomMenuStep loom_menu_stack_rows(uint64_t stack, size_t level, intptr_t parent, bool submenus, bool from, double x, double y, bool keyboard, const LoomMenuRowText *_Nonnull rows, size_t count, const uint8_t *_Nonnull text, size_t size);
LoomMenuStep loom_menu_stack_select(uint64_t stack, size_t level, intptr_t row, bool reveals);
LoomMenuStep loom_menu_stack_pointer(uint64_t stack, size_t level, LoomMenuPointerEvent event);
LoomMenuStep loom_menu_stack_due(uint64_t stack, const LoomMenuPointerSpot *_Nonnull spots, size_t count);
LoomMenuStep loom_menu_stack_shortcut(uint64_t stack, size_t level, size_t row);
LoomMenuStep loom_menu_stack_exited(uint64_t stack, size_t level, bool handles, bool leaves, bool inside);
LoomMenuStep loom_menu_stack_key(uint64_t stack, LoomMenuStroke stroke, const uint8_t *_Nonnull text, size_t size);
LoomMenuStep loom_menu_stack_child(uint64_t stack, size_t level, intptr_t row, bool empty, bool canLoad, bool keyboard);
LoomMenuStep loom_menu_stack_loaded(uint64_t stack, size_t level, intptr_t row, LoomMenuArrival arrival);
#endif
