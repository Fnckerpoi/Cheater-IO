#ifndef CHEATER_586_CARDS_H
#define CHEATER_586_CARDS_H
#include "editor.h"
#include <string.h>

#define BR_AA "turbo_ui_card_c586_aa"
#define BR_SCADA "turbo_ui_card_c586_scada"
#define BR_CMD "cheater_cards_v2"
#define BR_LINE 48

/* Zero-initialized by the existing UI controller. No pointers into inbound messages. */
typedef struct {
    uint32_t sequence, received, aa_ms, sensor_ms, pressure;
    int temperature;
    unsigned status, dirty;
    char input[BR_LINE+1], summary[BR_LINE+1];
} BridgeCards;

static inline bool br_number(const char **p, const char *end, int min, int max, int *out) {
    const char *s = *p;
    bool minus = s < end && *s == '-';
    if (minus) s++;
    if (s == end || *s < '0' || *s > '9') return false;
    const char *first = s;
    int n = 0;
    while (s < end && *s >= '0' && *s <= '9') {
        if (s - first >= 6) return false;
        n = n * 10 + (*s++ - '0');
    }
    if ((*first == '0' && s - first != 1) || (minus && !n)) return false;
    if (minus) n = -n;
    if (n < min || n > max) return false;
    *out = n;
    *p = s;
    return true;
}

extern bool tce_utf8(const uint8_t *, size_t);
static inline bool br_copy_line(char *out, const char *p, const char *end) {
    size_t n = (size_t)(end - p);
    if (n > BR_LINE || !tce_utf8((const uint8_t *)p, n)) return false;
    for (size_t i=0; i<n; i++) if (p[i] == '|') return false;
    memcpy(out, p, n);
    out[n] = 0;
    return true;
}

/* Numeric base plus optional |input|summary. Each frame replaces the entire preview. */
static inline bool br_accept(BridgeCards *c, const char *p, size_t len, uint32_t seq, uint32_t now) {
    if (!c || !p || !len || len > 32 + 2 * BR_LINE || !seq) return false;
    if (c->sequence && (seq == c->sequence || seq - c->sequence >= 0x80000000u)) return false;
    const char *end = p + len;
    int status, aa, temp, pa, sensor;
    if (!br_number(&p, end, 0, 8, &status) || p == end || *p++ != '|' ||
        !br_number(&p, end, 0, 90000, &aa) || p == end || *p++ != '|' ||
        !br_number(&p, end, -4000, 12500, &temp) || p == end || *p++ != '|' ||
        !br_number(&p, end, 0, 120000, &pa) || p == end || *p++ != '|' ||
        !br_number(&p, end, 0, 10000, &sensor)) return false;
    if ((!aa != !status) || (sensor ? pa < 30000 : (pa || temp))) return false;
    BridgeCards next = {.sequence=seq, .received=now, .aa_ms=(unsigned)aa, .sensor_ms=(unsigned)sensor,
                        .pressure=(unsigned)pa, .temperature=temp, .status=(unsigned)status, .dirty=c->dirty};
    if (p != end) {
        if (!aa || *p++ != '|') return false;
        const char *input = p;
        while (p < end && *p != '|') p++;
        if (p == end || p == input || !br_copy_line(next.input, input, p)) return false;
        p++;
        if (p != end && (status != 5 || !br_copy_line(next.summary, p, end))) return false;
    }
    if (c->status != next.status || strcmp(c->input, next.input) || strcmp(c->summary, next.summary)) next.dirty |= 1;
    if (c->temperature != temp || c->pressure != next.pressure) next.dirty |= 2;
    *c = next;
    return true;
}

/* UI tick and render path both expire old readings. Link loss starts a new sequence domain. */
static inline void br_expire(BridgeCards *c, uint32_t now, bool connected) {
    uint32_t age = now - c->received;
    if (!connected) c->sequence = 0;
    if (c->status && (!connected || age >= 6000 || age >= c->aa_ms)) {
        c->status = 0; c->aa_ms = 0; c->dirty |= 1;
        memset(c->input, 0, sizeof c->input);
        memset(c->summary, 0, sizeof c->summary);
    }
    if (c->pressure && (!connected || age >= 6000 || age >= c->sensor_ms)) {
        c->temperature = 0; c->pressure = 0; c->sensor_ms = 0; c->dirty |= 2;
    }
}

/* The descriptor alone cannot distinguish a stale or unrelated template. */
static inline unsigned br_slot(const char *id) {
    return !id ? 0 : !strcmp(id, BR_AA) ? 1u : !strcmp(id, BR_SCADA) ? 2u : 0;
}

static inline const char *br_layout(unsigned mask, const char *id, const char *name) {
    unsigned bit = br_slot(id);
    if (!(mask & bit) || !name || strcmp(name, bit == 1 ? "FPS-Agent工作台" : "FPS-SCADA")) return NULL;
    return bit == 1 ? "agent-1" : "scada-1";
}

static inline bool br_template(unsigned bit, const TCEDocument *d) {
    static const uint8_t y[2][4] = {{10,54,92,140}, {14,74,132,0}};
    static const uint8_t font[2][4] = {{20,16,16,24}, {20,28,20,0}};
    if ((bit != 1 && bit != 2) || !d || d->pixels || d->count != (bit == 1 ? 4u : 3u)) return false;
    for (unsigned i=0; i<d->count; i++) {
        const TCEItem *q = &d->items[i];
        const char *text = i ? "--" : bit == 1 ? "FPS-Agent工作台" : "FPS-SCADA";
        if (q->type != TCE_TEXT || q->x != 12 || q->w != 232 || q->h != 40 || q->b != 1 ||
            q->y != y[bit-1][i] || q->a != font[bit-1][i] || !q->data ||
            q->length != strlen(text) || memcmp(q->data, text, q->length)) return false;
    }
    return true;
}

static inline void br_forget(BridgeCards *c, unsigned *mask, unsigned bits) {
    *mask &= ~bits;
    if (bits & 1) {
        if (c->status) c->dirty |= 1;
        c->status = 0; c->aa_ms = 0;
        memset(c->input, 0, sizeof c->input);
        memset(c->summary, 0, sizeof c->summary);
    }
    if (bits & 2) {
        if (c->pressure) c->dirty |= 2;
        c->temperature = 0; c->pressure = 0; c->sensor_ms = 0;
    }
}

/* Commit the whole frame only when every supplied source has a matching layout. */
static inline bool br_deliver(BridgeCards *c, unsigned mask, const char *p, size_t len, uint32_t seq, uint32_t now) {
    if (!mask) return false;
    BridgeCards next = *c;
    if (!br_accept(&next, p, len, seq, now) || (next.status && !(mask & 1)) ||
        (next.pressure && !(mask & 2))) return false;
    *c = next;
    return true;
}

static inline const char *br_status(unsigned s) {
    switch (s) {
        case 1: return "已选会话"; case 2: return "已提交"; case 3: return "执行中";
        case 4: return "等待审批"; case 5: return "已完成"; case 6: return "执行失败";
        case 7: return "空闲"; case 8: return "状态待查询"; default: return "--";
    }
}

/* Inputs are already bounded by br_accept; at most 11 visible ASCII bytes. */
static inline void br_fixed(char out[16], int value, const char *suffix) {
    unsigned n = value < 0 ? (unsigned)-value : (unsigned)value;
    char *s = out;
    if (value < 0) *s++ = '-';
    if (n >= 10000) *s++ = (char)('0' + n / 10000);
    if (n >= 1000) *s++ = (char)('0' + (n / 1000) % 10);
    *s++ = (char)('0' + (n / 100) % 10); *s++ = '.';
    *s++ = (char)('0' + (n / 10) % 10); *s++ = (char)('0' + n % 10);
    while (*suffix) *s++ = *suffix++;
    *s = 0;
}

static inline void br_label(TCEItem *item, const char *text) {
    item->data = (const uint8_t *)text; item->length = (uint16_t)strlen(text);
}

/* Only override a decoded, reserved card template. Scratch is owned by the drawing call. */
static inline void br_bind(const BridgeCards *c, const char *id, TCEDocument *d, char scratch[2][16]) {
    if (!c || !id || !d) return;
    bool aa = !strcmp(id, BR_AA);
    if ((!aa && strcmp(id, BR_SCADA)) || d->count != (aa ? 4u : 3u)) return;
    for (unsigned i=0; i<d->count; i++) if (d->items[i].type != TCE_TEXT) return;
    if (aa) {
        bool show = c->status == 5 && c->input[0] && c->summary[0];
        br_label(&d->items[1], c->input);
        br_label(&d->items[2], show ? c->summary : "");
        d->items[1].y = show ? 54 : 66;
        d->items[3].y = show ? 140 : c->input[0] ? 118 : 90;
        br_label(&d->items[3], br_status(c->status));
    } else {
        if (c->pressure) {
            br_fixed(scratch[0], c->temperature, " C");
            br_fixed(scratch[1], (int)((c->pressure + 5) / 10), " kPa");
        }
        br_label(&d->items[1], c->pressure ? scratch[0] : "--");
        br_label(&d->items[2], c->pressure ? scratch[1] : "--");
    }
}

/* Only the unmodified output of tce_decode may enter here. */
static inline void br_present(BridgeCards *c, unsigned *mask, const char *id, TCEDocument *d, char scratch[2][16]) {
    unsigned bit = br_slot(id);
    if (!bit) return;
    if (!br_template(bit, d)) { br_forget(c, mask, bit); return; }
    *mask |= bit;
    br_bind(c, id, d, scratch);
}
#endif
