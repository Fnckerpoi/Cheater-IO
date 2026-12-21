#include "cards.h"
#include "compat.h"
#include <assert.h>
#include <stdio.h>

static void check(const TCEItem *item, const char *expected) {
    assert(item->type == TCE_TEXT && item->length == strlen(expected));
    assert(!memcmp(item->data, expected, item->length));
}

static TCEDocument decode(const char *text, uint8_t *bytes) {
    TCEDocument doc;
    size_t n = tce_unbase64(text, strlen(text), bytes, TCE_MAX_BYTES);
    assert(n && tce_decode(bytes, n, &doc));
    check(&doc.items[1], "--");
    return doc;
}

// Logical time only. A live SCADA feed must not prolong a stale workbench value.
static void check_continuous_updates(void) {
    BridgeCards cards = {0};
    uint32_t seq = UINT32_MAX - 3u;
    const uint32_t start = UINT32_MAX - 3000u;
    for (unsigned step = 0; step < 10000; step++) {
        const uint32_t now = start + step * 2000u;
        const unsigned remaining = step < 45 ? 90000u - step * 2000u : 0;
        char frame[33];
        int len = snprintf(frame, sizeof frame, "%u|%u|2571|101920|10000", remaining ? 3u : 0u, remaining);
        assert(len > 0 && (size_t)len < sizeof frame);
        if (++seq == 0) ++seq;
        br_expire(&cards, now, true);
        assert(br_accept(&cards, frame, (size_t)len, seq, now));
        assert(cards.status == (remaining ? 3u : 0u) && cards.pressure == 101920);
        assert(cards.dirty == (step == 0 ? 3u : step == 45 ? 1u : 0u));
        cards.dirty = 0;
        assert(!br_accept(&cards, frame, (size_t)len, seq, now + 1000));
        assert(cards.received == now && !cards.dirty);
    }
    uint32_t last = cards.received;
    br_expire(&cards, last + 5999, true);
    assert(cards.pressure == 101920 && !cards.dirty);
    br_expire(&cards, last + 6000, true);
    assert(!cards.pressure && !cards.temperature && cards.dirty == 2);
    br_expire(&cards, last + 6001, false);
    assert(!cards.sequence);
    const char *fresh = "7|90000|0|0|0";
    assert(br_accept(&cards, fresh, strlen(fresh), 1, last + 6002));
    assert(cards.status == 7 && !cards.pressure);
    puts("10000 logical updates: independent expiry, duplicate rejection, wraparound and reconnect passed.");
}

// Every production render receives a newly decoded document. Copy the original
// template here so repeated test draws exercise the same pre-binding checks.
static TCEDocument draw(BridgeCards *cards, const char *id, TCEDocument original, char scratch[2][16]) {
    unsigned mask = 0;
    br_present(cards, &mask, id, &original, scratch);
    assert(mask == br_slot(id));
    return original;
}

static void check_turns(TCEDocument aa, char **updates) {
    BridgeCards c = {0};
    char scratch[2][16];
    TCEDocument original = aa;
    const char *inputs[] = {"问 检查构建", "问 核对温度", "问 核对温度"};
    const char *outputs[] = {"答 构建通过", "", "答 温度正常"};
    for (unsigned i=0; i<3; i++) {
        c.dirty = 0;
        assert(br_accept(&c, updates[i], strlen(updates[i]), i+1, i*100));
        assert(c.dirty == (i ? 1u : 3u) && c.pressure == 101920 && c.temperature == 2571);
        aa = draw(&c, BR_AA, original, scratch);
        check(&aa.items[1], inputs[i]); check(&aa.items[2], outputs[i]);
        check(&aa.items[3], i == 1 ? "执行中" : "已完成");
        assert(aa.items[3].y == (i == 1 ? 118 : 140));
        if (i == 1) for (unsigned j=0; j<sizeof c.summary; j++) assert(!c.summary[j]);
    }
    c.dirty = 0;
    const char *update = "5|89000|2571|101920|500|问 核对温度|答 已复核";
    assert(br_accept(&c, update, strlen(update), 4, 300) && c.dirty == 1);
    c.dirty = 0;
    assert(br_accept(&c, update, strlen(update), 5, 400) && !c.dirty);
    const char *bad[] = {"3|90|0|0|0|a|stale", "5|90|0|0|0||x", "0|0|0|0|0|a|",
                         "5|90|0|0|0|a|b|c", "5|90|0|0|0|a|\xff", "5|90|0|0|0|a|b\nc",
                         "5|90|0|0|0|123456789012345678901234567890123456789012345678901|"};
    for (unsigned i=0; i<sizeof bad/sizeof *bad; i++) {
        assert(!br_accept(&c, bad[i], strlen(bad[i]), 6, 500));
        assert(!strcmp(c.summary, "答 已复核") && c.sequence == 5 && !c.dirty);
    }
    br_expire(&c, 6400, true);
    aa = draw(&c, BR_AA, original, scratch);
    check(&aa.items[1], ""); check(&aa.items[2], ""); check(&aa.items[3], "--");
    assert(br_accept(&c, update, strlen(update), 6, 6500));
    br_expire(&c, 6501, false);
    assert(!c.input[0] && !c.summary[0]);
    puts("Completed to running to completed: current input, hidden reply, final answer, expiry passed.");
}

static void check_delivery(TCEDocument aa, TCEDocument scada, char **data) {
    BridgeCards c = {0};
    char scratch[2][16];
    TCEDocument original = aa, right = scada;
    const char *status[] = {"已完成", "执行中", "--", "已完成"};
    for (unsigned i = 0; i < 4; i++) {
        uint32_t now = i * 1000;
        if (i >= 2) br_expire(&c, now, false);
        assert(br_accept(&c, data[i], strlen(data[i]), i + 3, now));
        aa = draw(&c, BR_AA, original, scratch);
        scada = draw(&c, BR_SCADA, right, scratch);
        check(&aa.items[1], i == 2 ? "" : "问 核对温度");
        check(&aa.items[2], i == 0 || i == 3 ? "答 温度正常" : "");
        check(&aa.items[3], status[i]);
        check(&scada.items[1], i % 2 ? "--" : "25.71 C");
        check(&scada.items[2], i % 2 ? "--" : "101.92 kPa");
    }
    puts("Swift session to native card labels passed: dual, stale sensor, sensor-only, agent-only.");
}

static void check_layouts(TCEDocument aa, TCEDocument sensor) {
    BridgeCards c = {0};
    unsigned mask = 0;
    char scratch[2][16];
    const char *both = "5|800|2571|101920|700|input|summary";
    assert(!br_deliver(&c, mask, both, strlen(both), 1, 0));
    TCEDocument doc = sensor;
    br_present(&c, &mask, BR_SCADA, &doc, scratch);
    assert(mask == 2 && !br_layout(mask, BR_SCADA, "SCADA"));
    assert(!strcmp(br_layout(mask, BR_SCADA, "FPS-SCADA"), "scada-1"));
    assert(!br_deliver(&c, mask, both, strlen(both), 1, 1));
    assert(!c.sequence && !c.input[0]);
    const char *single = "0|0|2571|101920|700";
    assert(br_deliver(&c, mask, single, strlen(single), 1, 2));
    doc = aa;
    br_present(&c, &mask, BR_AA, &doc, scratch);
    assert(mask == 3 && !strcmp(br_layout(mask, BR_AA, "FPS-Agent工作台"), "agent-1"));
    for (unsigned i = 0; i < 11; i++) {
        doc = aa;
        br_present(&c, &mask, BR_AA, &doc, scratch);
        assert(br_deliver(&c, mask, both, strlen(both), i+2, 3+i));
        doc = aa;
        switch (i) {
            case 0: doc.items[0].data = (const uint8_t *)"wrong"; doc.items[0].length = 5; break;
            case 1: doc.items[1].data = (const uint8_t *)"xx"; break;
            case 2: doc.items[1].type = TCE_FRAME; break;
            case 3: doc.items[1].x += 2; break;
            case 4: doc.items[1].y += 2; break;
            case 5: doc.items[2].w -= 2; break;
            case 6: doc.items[2].h -= 2; break;
            case 7: doc.items[3].a = 16; break;
            case 8: doc.items[3].b = 0; break;
            case 9: doc.count = 3; break;
            case 10: doc.items[3].data = NULL; break;
        }
        br_present(&c, &mask, BR_AA, &doc, scratch);
        assert(mask == 2 && !c.status && !c.input[0] && !c.summary[0] && c.pressure == 101920);
        assert(!br_deliver(&c, mask, both, strlen(both), i+3, 4+i));
    }
    doc = aa;
    br_present(&c, &mask, BR_AA, &doc, scratch);
    assert(br_deliver(&c, mask, both, strlen(both), 13, 20));
    doc = aa;
    br_present(&c, &mask, BR_AA, &doc, scratch);
    check(&doc.items[1], "input"); check(&doc.items[2], "summary");
    doc = sensor;
    br_present(&c, &mask, BR_SCADA, &doc, scratch);
    check(&doc.items[1], "25.71 C"); check(&doc.items[2], "101.92 kPa");
    br_present(&c, &mask, BR_SCADA, NULL, scratch);
    assert(mask == 1 && !c.pressure && c.status == 5);
    br_forget(&c, &mask, 3);
    assert(!mask && !c.input[0] && c.sequence == 13);
    assert(!br_deliver(&c, mask, both, strlen(both), 14, 21));
    puts("Template check passed: both IDs, 11 mutations, selective revocation and atomic updates.");
}

int main(int argc, char **argv) {
    assert(argc == 11 || argc == 14);
    // A foreground/background handoff is not a disconnect. Keep rejecting old updates,
    // including when the previous sender never received its acknowledgement.
    BridgeCards handoff = {0};
    const char *clear = "0|0|0|0|0";
    assert(br_accept(&handoff, clear, strlen(clear), 2, 0));
    br_expire(&handoff, 6000, true);
    assert(!br_accept(&handoff, clear, strlen(clear), 2, 6001));
    assert(br_accept(&handoff, clear, strlen(clear), 4, 6002));
    assert(!br_accept(&handoff, clear, strlen(clear), 2, 6003));
    assert(br_accept(&handoff, clear, strlen(clear), 6, 6004));
    puts("Connected handoff passed: old sequence refused, next publishers accepted.");
    check_continuous_updates();
    uint8_t a[TCE_MAX_BYTES], b[TCE_MAX_BYTES];
    TCEDocument aa = decode(argv[1], a), sensor = decode(argv[2], b);
    assert(aa.count == 4 && sensor.count == 3);
    check(&aa.items[0], "FPS-Agent工作台");
    check(&aa.items[2], "--"); check(&aa.items[3], "--");
    check_layouts(aa, sensor);
    check_turns(aa, argv + 4);
    check_delivery(aa, sensor, argv + 7);
    check(&sensor.items[0], "FPS-SCADA");
    if (argc == 14) {
        assert(!strcmp(argv[13], "2") || !strcmp(argv[13], "200"));
        const unsigned first = !strcmp(argv[13], "2") ? 2 : 200;
        BridgeCards relay = {0};
        char scratch[2][16];
        unsigned mask = 0;
        assert(!br_deliver(&relay, mask, argv[11], strlen(argv[11]), first, 0));
        TCEDocument initialLeft = aa, initialRight = sensor;
        br_present(&relay, &mask, BR_AA, &initialLeft, scratch);
        br_present(&relay, &mask, BR_SCADA, &initialRight, scratch);
        assert(mask == 3);
        for (unsigned i=0; i<2; i++) {
            const char *frame = argv[11+i];
            assert(br_deliver(&relay, mask, frame, strlen(frame), first+i, 2000*i));
            TCEDocument left = aa, right = sensor;
            br_present(&relay, &mask, BR_AA, &left, scratch);
            br_present(&relay, &mask, BR_SCADA, &right, scratch);
            check(&left.items[3], i ? "已完成" : "执行中");
            check(&right.items[1], i ? "26.03 C" : "25.71 C");
            check(&right.items[2], i ? "101.87 kPa" : "101.92 kPa");
        }
        br_expire(&relay, 8000, true);
        assert(!relay.status && !relay.pressure);
        puts("R3 offline relay: two TypeScript snapshots -> Swift -> native labels and expiry passed.");
    }
    TDCRegistry reg = {0};
    TDCRow native[] = {{.id="1",.component=1},{.id="2",.component=2}};
    TDCRow custom[] = {{.kind=1,.id=BR_AA,.component=1000,.name="FPS-Agent工作台"},
                       {.kind=1,.id=BR_SCADA,.component=1000,.name="FPS-SCADA"}};
    assert(tdc_refresh(&reg, native, 2, custom, 2));
    assert(reg.count == 4 && tdc_find(&reg, "1") < tdc_find(&reg, "2"));
    assert(tdc_find(&reg, BR_AA) >= 0 && tdc_find(&reg, BR_SCADA) >= 0);
    BridgeCards c = {0};
    uint32_t start = UINT32_MAX - 250;
    assert(br_accept(&c, argv[3], strlen(argv[3]), 130, start));
    assert(c.dirty == 3);
    char buf[2][16];
    TCEDocument right = sensor;
    aa = draw(&c, "turbo_ui_card_other", aa, buf);
    check(&aa.items[1], "--");
    aa = draw(&c, BR_AA, aa, buf);
    sensor = draw(&c, BR_SCADA, right, buf);
    check(&aa.items[1], ""); check(&aa.items[2], ""); check(&aa.items[3], "执行中");
    check(&sensor.items[1], "25.71 C");
    check(&sensor.items[2], "101.92 kPa");
    printf("Synthetic R2 labels: %s | %s | %s\n", aa.items[3].data, buf[0], buf[1]);
    c.dirty = 0;
    const char *bad[] = {"0|0|0|0", "0|0|0|0|0X", "3|0|0|0|0", "0|0|-0|0|0",
        "9|1|0|0|0", "3|90001|0|0|0", "0|0|0|0|1", "0|0|0|30000|10001",
        "0|0|0|120001|1", "0|0|-4001|30000|1", "0|0|01|30000|1", "0|0|1|30000|0"};
    for (unsigned i=0;i<sizeof(bad)/sizeof(*bad);i++)
        assert(!br_accept(&c, bad[i], strlen(bad[i]), 131, start+1));
    assert(!br_accept(&c,argv[3],strlen(argv[3]),130,start+499));
    assert(!br_accept(&c,argv[3],strlen(argv[3]),129,start+499));
    br_expire(&c,start+499,true);
    assert(c.dirty == 0 && c.received == start && c.sequence == 130);
    br_expire(&c,start+500,true);
    assert(c.dirty == 2 && c.status == 3 && !c.pressure);
    sensor = draw(&c, BR_SCADA, right, buf);
    check(&sensor.items[1], "--"); check(&sensor.items[2], "--");
    br_expire(&c,start+6000,true);
    assert(!c.status && c.dirty == 3);
    const char *edge = "7|1|-4000|120000|10000";
    assert(br_accept(&c,edge,strlen(edge),131,50000));
    br_expire(&c,50001,true);
    assert(!c.status && c.pressure == 120000);
    sensor = draw(&c, BR_SCADA, right, buf);
    check(&sensor.items[1], "-40.00 C"); check(&sensor.items[2], "120.00 kPa");
    c.dirty = 0;
    const char *same = "0|0|-4000|120000|9000";
    assert(br_accept(&c,same,strlen(same),132,50002));
    assert(!c.dirty);
    br_expire(&c,50003,false);
    assert(!c.status && !c.pressure && !c.sequence);
    assert(br_accept(&c,argv[3],strlen(argv[3]),1,50003));
    assert(br_accept(&c,"0|0|0|0|0",9,2,50004));
    assert(!c.pressure && !c.status);
    puts("Registry, templates, state, expiry, disconnect and invalid frames passed.");
    return 0;
}
