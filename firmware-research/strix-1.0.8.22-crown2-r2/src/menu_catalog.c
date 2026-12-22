#include "menu_catalog.h"
#include <string.h>

typedef struct {
    uint32_t vtable;
    uint32_t apps_begin, apps_end, apps_capacity;
    uint32_t plugin_begin, plugin_end, plugin_capacity;
    uint32_t slot_begin, slot_end, slot_capacity;
    uint8_t between[TIO107_MENU_SELECTED - 0x28];
    uint32_t selected;
} StockSelection;

_Static_assert(offsetof(StockSelection, apps_begin) == 0x04, "Venus1 apps vector ABI");
_Static_assert(offsetof(StockSelection, plugin_begin) == 0x10, "Venus1 plugin vector ABI");
_Static_assert(offsetof(StockSelection, selected) == TIO107_MENU_SELECTED, "Venus1 selection ABI");
_Static_assert(TIO_STOCK_MENU_BYTES == TIO107_MENU_OWNER_BYTES, "menu allocation ABI");
_Static_assert(sizeof(TIO107StockWheel) == 0x50 &&
               offsetof(TIO107StockWheel, spring) == 0xc &&
               offsetof(TIO107StockWheel, overscroll) == 0x10 &&
               offsetof(TIO107StockWheel, direction) == 0x14 &&
               offsetof(TIO107StockWheel, quiet_ms) == 0x3c,
               "native wheel state ABI");

typedef struct {
    uint8_t accepted, changed;
    uint16_t reserved;
    uint32_t previous, selected;
} StockWheelResult;

_Static_assert(sizeof(StockWheelResult) == 12 && offsetof(StockWheelResult, selected) == 8,
               "native wheel result ABI");
extern StockWheelResult stock_wheel_accumulate(TIO107StockWheel *, int delta);
extern void stock_wheel_snap(TIO107StockWheel *, unsigned selection);

enum {
    STOCK_APP_BYTES = 20,
    STOCK_PLUGIN_BYTES = 40,
    STOCK_APP_MAX = 24,
};

static const char *read_libcxx_sso(const uint32_t *record, size_t *out_len) {
    uint32_t w0 = record[0];
    size_t length = (w0 & 1u) ? record[1] : ((w0 & 0xffu) >> 1);
    if (!length || length >= TIO107_PLUGIN_NAME || (!(w0 & 1u) && length > 10)) return NULL;
    const char *id = (w0 & 1u) ? (const char *)(uintptr_t)record[2] : ((const char *)record + 1);
    if (!id || id[length]) return NULL;
    if (out_len) *out_len = length;
    return id;
}

static int known_stock_item(const char *id) {
    static const char *const builtin[TIO107_STOCK_APPS] = {
        "com.rayneo.liteos.recorder",
        "com.rayneo.liteos.aiSubtitle",
        "com.rayneo.liteos.conversationAssist",
        "com.rayneo.liteos.todo",
        "com.rayneo.liteos.navigation",
        "com.rayneo.liteos.prompter",
        "com.rayneo.liteos.ai_memory",
        "com.rayneo.liteos.focusmode",
    };
    for (unsigned i = 0; i < TIO107_STOCK_APPS; ++i) {
        if (!strcmp(id, builtin[i])) return (int)i;
    }
    if (!strcmp(id, "com.rayneo.liteos.workpal")) return (int)TIO107_WORKPAL;
    if (!strcmp(id, "com.rayneo.liteos.musechat")) return (int)TIO107_MUSECHAT;
    if (!strcmp(id, "com.rayneo.liteos.translation")) return (int)TIO107_TRANSLATION;
    return -1;
}

static bool append_string_item(TIO107Menu *next, unsigned *pcount, const char *id, size_t len, int8_t stock_pos) {
    if (*pcount >= TIO107_PLUGIN_MAX || next->count >= TIO107_MENU_MAX) return false;
    for (unsigned j = 0; j < *pcount; ++j) {
        if (!strcmp(id, next->plugin_ids[j])) return false;
    }
    memcpy(next->plugin_ids[*pcount], id, len + 1);
    next->entries[next->count++] = (TIO107Choice){(uint8_t)(TIO107_PLUGIN_FIRST + *pcount), stock_pos};
    (*pcount)++;
    return true;
}

bool tio107_menu_from_owner(TIO107Menu *menu, const void *owner) {
    const StockSelection *stock = owner;
    if (!menu || !stock) return false;

    uint32_t a_start = stock->apps_begin, a_end = stock->apps_end, a_cap = stock->apps_capacity;
    if (a_end < a_start || a_cap < a_end || (a_start & 3u) || (a_end - a_start) % STOCK_APP_BYTES ||
        (!a_start && (a_end || a_cap))) return false;
    unsigned app_count = (a_end - a_start) / STOCK_APP_BYTES;
    if (!app_count || app_count > STOCK_APP_MAX) return false;

    uint32_t p_start = stock->plugin_begin, p_end = stock->plugin_end, p_cap = stock->plugin_capacity;
    if (p_end < p_start || p_cap < p_end || (p_start & 3u) || (p_end - p_start) % STOCK_PLUGIN_BYTES ||
        (!p_start && (p_end || p_cap))) return false;
    unsigned plugin_count = (p_end - p_start) / STOCK_PLUGIN_BYTES;
    if (plugin_count > TIO107_PLUGIN_MAX) return false;

    uint32_t seen = 0;
    unsigned extra_count = 0;
    TIO107Menu next = {0};

    for (unsigned i = 0; i < app_count; ++i) {
        size_t len = 0;
        const uint32_t *rec = (const uint32_t *)(uintptr_t)(a_start + i * STOCK_APP_BYTES);
        const char *id = read_libcxx_sso(rec, &len);
        if (!id) return false;
        int known = known_stock_item(id);
        if (known >= 0) {
            const uint32_t bit = UINT32_C(1) << (unsigned)known;
            if ((seen & bit) || next.count >= TIO107_MENU_MAX) return false;
            seen |= bit;
            next.entries[next.count++] = (TIO107Choice){(uint8_t)known, (int8_t)i};
        } else {
            if (!append_string_item(&next, &extra_count, id, len, (int8_t)i)) return false;
        }
    }

    for (unsigned i = 0; i < plugin_count; ++i) {
        size_t len = 0;
        const uint32_t *rec = (const uint32_t *)(uintptr_t)(p_start + i * STOCK_PLUGIN_BYTES);
        const char *id = read_libcxx_sso(rec, &len);
        if (!id) return false;
        if (!append_string_item(&next, &extra_count, id, len, (int8_t)(app_count + i))) return false;
    }

    if (next.count >= TIO107_MENU_MAX) return false;
    next.entries[next.count++] = (TIO107Choice){TIO_SLOT_APPS, -1};

    unsigned total_native = app_count + plugin_count;
    next.selection = stock->selected < total_native ? (uint8_t)stock->selected : 0;
    TIO107Choice previous;
    if (tio107_menu_current(menu, &previous)) {
        for (unsigned i = 0; i < next.count; ++i) {
            const unsigned item = next.entries[i].item;
            bool same = item == previous.item;
            if (item >= TIO107_PLUGIN_FIRST && previous.item >= TIO107_PLUGIN_FIRST &&
                previous.item < TIO107_MENU_MAX) {
                same = !strcmp(next.plugin_ids[item - TIO107_PLUGIN_FIRST],
                               menu->plugin_ids[previous.item - TIO107_PLUGIN_FIRST]);
            }
            if (same) {
                next.selection = (uint8_t)i;
                break;
            }
        }
    }
    *menu = next;
    return true;
}

bool tio107_menu_snapshot(TIO107Menu *menu, const TIO107StockEntry *stock, size_t count,
                          unsigned native_selection) {
    return tio107_menu_snapshot_plugins(menu, stock, count, NULL, 0, native_selection);
}

bool tio107_menu_snapshot_plugins(TIO107Menu *menu, const TIO107StockEntry *stock, size_t count,
                                  const char *const *plugins, size_t plugin_count,
                                  unsigned native_selection) {
    if (!menu || !stock || !count || count > TIO107_STOCK_APPS + 1u ||
        plugin_count > TIO107_PLUGIN_MAX || (plugin_count && !plugins)) return false;
    uint32_t seen = 0;
    TIO107Menu next = {0};
    for (size_t position = 0; position < count; ++position) {
        unsigned item;
        if (stock[position].type == TIO107_WORKPAL_TYPE) {
            item = TIO107_WORKPAL;
        } else {
            item = stock[position].id;
            if (item >= TIO107_STOCK_APPS) return false;
        }
        const uint32_t bit = UINT32_C(1) << item;
        if (seen & bit) return false;
        seen |= bit;
        next.entries[next.count++] = (TIO107Choice){(uint8_t)item, (int8_t)position};
    }
    for (unsigned i = 0; i < plugin_count; ++i) {
        if (!plugins[i]) return false;
        unsigned n = 0;
        while (n < TIO107_PLUGIN_NAME && plugins[i][n]) ++n;
        if (!n || n == TIO107_PLUGIN_NAME) return false;
        for (unsigned j = 0; j < i; ++j) if (!strcmp(plugins[i], next.plugin_ids[j])) return false;
        memcpy(next.plugin_ids[i], plugins[i], n + 1);
        next.entries[next.count++] = (TIO107Choice){(uint8_t)(TIO107_PLUGIN_FIRST + i), (int8_t)(count + i)};
    }
    next.entries[next.count++] = (TIO107Choice){TIO_SLOT_APPS, -1};

    TIO107Choice previous;
    next.selection = native_selection < count + plugin_count ? (uint8_t)native_selection : 0;
    if (tio107_menu_current(menu, &previous)) {
        for (unsigned i = 0; i < next.count; ++i) {
            const unsigned item = next.entries[i].item;
            bool same = item == previous.item;
            if (item >= TIO107_PLUGIN_FIRST && previous.item >= TIO107_PLUGIN_FIRST &&
                previous.item < TIO107_MENU_MAX)
                same = !strcmp(next.plugin_ids[item - TIO107_PLUGIN_FIRST],
                               menu->plugin_ids[previous.item - TIO107_PLUGIN_FIRST]);
            if (same) {
                next.selection = (uint8_t)i;
                break;
            }
        }
    }
    *menu = next;
    return true;
}

bool tio107_menu_turn(TIO107Menu *menu, int delta) {
    TIO107Choice selected;
    if (!tio107_menu_current(menu, &selected)) return false;
    if (delta > 0 && menu->selection + 1u < menu->count) {
        menu->selection++;
        return true;
    }
    if (delta < 0 && menu->selection > 0) {
        menu->selection--;
        return true;
    }
    return false;
}

bool tio107_menu_same_layout(const TIO107Menu *left, const TIO107Menu *right) {
    return left->count <= TIO107_MENU_MAX && left->count == right->count &&
        !memcmp(left->entries, right->entries, left->count * sizeof(*left->entries)) &&
        !memcmp(left->plugin_ids, right->plugin_ids, sizeof left->plugin_ids);
}

bool tio107_menu_wheel(const TIO107Menu *menu, TIO107MenuWheel *wheel,
                      const TIO107StockWheel *original, int delta, bool keep_direction, uint32_t now) {
    if ((delta >= -1 && delta <= 1) || !menu->count || menu->count > TIO107_MENU_MAX ||
        menu->selection >= menu->count) return false;
    TIO107StockWheel *state = &wheel->stock;
    uint32_t quiet_ms = original->quiet_ms;
    if (state->count != menu->count) {
        *state = *original;
        state->count = menu->count;
        state->spring = state->overscroll = 0;
        stock_wheel_snap(state, menu->selection);
    } else if ((uint32_t)(now - wheel->last_input_ms) >= (quiet_ms ? quiet_ms : 100) ||
               state->direction != keep_direction) {
        stock_wheel_snap(state, state->selected);
    }
    wheel->last_input_ms = now;
    state->direction = keep_direction;
    unsigned previous = state->selected;
    StockWheelResult next = stock_wheel_accumulate(state, delta);
    if (!next.accepted || !next.changed) return false;
    unsigned selected = next.selected;
    if (selected > previous + 1) selected = previous + 1;
    if (previous > selected + 1) selected = previous - 1;
    if (selected != next.selected) stock_wheel_snap(state, selected);
    return selected != previous;
}

bool tio107_menu_current(const TIO107Menu *menu, TIO107Choice *choice) {
    if (!menu || !choice || menu->count > TIO107_MENU_MAX || menu->selection >= menu->count) return false;
    if (menu->entries[menu->selection].item >= TIO107_MENU_MAX) return false;
    *choice = menu->entries[menu->selection];
    return true;
}

bool tio107_menu_select_original(void *owner, const TIO107Menu *menu) {
    TIO107Choice target;
    if (!owner || !tio107_menu_current(menu, &target) || target.stock_position < 0) return false;
    TIO107Menu fresh = *menu;
    if (!tio107_menu_from_owner(&fresh, owner)) return false;
    TIO107Choice checked;
    if (!tio107_menu_current(&fresh, &checked) || checked.stock_position < 0) return false;
    if (target.item < TIO107_PLUGIN_FIRST ? checked.item != target.item :
       checked.item < TIO107_PLUGIN_FIRST ||
       strcmp(menu->plugin_ids[target.item - TIO107_PLUGIN_FIRST],
              fresh.plugin_ids[checked.item - TIO107_PLUGIN_FIRST])) return false;
    ((StockSelection *)owner)->selected = (uint32_t)checked.stock_position;
    return true;
}

bool tio107_menu_confirm(void *owner, const TIO107Menu *menu, bool (*stock)(void *),
                         bool (*custom)(void *, unsigned)) {
    TIO107Choice target;
    if (!owner || !tio107_menu_current(menu, &target)) return false;
    if (target.stock_position >= 0)
        return stock && tio107_menu_select_original(owner, menu) && stock(owner);
    return custom && target.item >= TIO107_STOCK_APPS && target.item < TIO107_WORKPAL &&
        custom(owner, target.item);
}
