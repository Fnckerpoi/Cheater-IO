// Version-scoped wrapper generators, testable without rewriting a real APK.
export function wrapExact(text, header, original, body) {
  if (text.includes(original + "(")) {
    const start = text.indexOf(header + "\n");
    if (start < 0) throw new Error("Missing OTA wrapper");
    const end = text.indexOf(".end method", start);
    if (end < 0) throw new Error("Truncated method");
    text = text.slice(0, start) + text.slice(end + 11);
  } else {
    if (text.split(header).length !== 2) throw new Error("OTA ABI mismatch");
    text = text.replace(
      header,
      header.replace(/ ([A-Za-z_][A-Za-z_0-9]*)\(/, " " + original + "("),
    );
  }
  return text + "\n" + header + "\n" + body + "\n.end method\n";
}

export function queueHookFor(profile, text) {
  const is115 = profile?.version === "1.1.5";
  const is110 = is115 || profile?.version === "1.1.0" || profile?.version === "1.1.1";
  const packet = is115 ? "a1" : "x0";
  const queue = is115 ? "d1" : "a1";
  const is136 = profile?.version === "1.0.36";
  const is120 = profile?.version === "1.0.20" || profile?.version === "1.0.30";
  const is107 = profile?.version === "1.0.7";
  const header = is110
    ? `.method public static s(Lcom/ffalconxr/mercury/coreconnect/${packet};)V`
    : is136
    ? ".method public static s(Lcom/ffalconxr/mercury/coreconnect/y0;)V"
    : is120
    ? ".method public static s(Lcom/ffalconxr/mercury/coreconnect/v0;)V"
    : is107
    ? ".method public static o(LY3/S;)V"
    : ".method public static o(LE3/Q;)V";
  const originalCall = is110
    ? `invoke-static {p0}, Lcom/ffalconxr/mercury/coreconnect/${queue};->turboioOriginal_s(Lcom/ffalconxr/mercury/coreconnect/${packet};)V`
    : is136
    ? "invoke-static {p0}, Lcom/ffalconxr/mercury/coreconnect/b1;->turboioOriginal_s(Lcom/ffalconxr/mercury/coreconnect/y0;)V"
    : is120
    ? "invoke-static {p0}, Lcom/ffalconxr/mercury/coreconnect/y0;->turboioOriginal_s(Lcom/ffalconxr/mercury/coreconnect/v0;)V"
    : is107
    ? "invoke-static {p0}, LY3/V;->turboioOriginal_o(LY3/S;)V"
    : "invoke-static {p0}, LE3/V;->turboioOriginal_o(LE3/Q;)V";

  return wrapExact(
    text,
    header,
    (is110 || is136 || is120) ? "turboioOriginal_s" : "turboioOriginal_o",
    `    .locals 1
    :ota_try
    invoke-static {p0}, Lcom/turboio/addon/QueueTap;->allow(Ljava/lang/Object;)Z
    move-result v0
    if-eqz v0, :ota_tap_blocked
    invoke-static {p0}, Lcom/turboio/addon/OfficialOtaBridge;->allowQueue(Ljava/lang/Object;)Ljava/lang/Boolean;
    move-result-object v0
    if-eqz v0, :ota_preparation_policy
    invoke-virtual {v0}, Ljava/lang/Boolean;->booleanValue()Z
    move-result v0
    if-eqz v0, :ota_blocked
    goto :ota_end
    :ota_preparation_policy
    invoke-static {p0}, Lcom/turboio/addon/OfficialOtaPreparation;->allowQueue(Ljava/lang/Object;)Ljava/lang/Boolean;
    move-result-object v0
    if-eqz v0, :ota_legacy_policy
    invoke-virtual {v0}, Ljava/lang/Boolean;->booleanValue()Z
    move-result v0
    if-eqz v0, :ota_blocked
    goto :ota_end
    :ota_legacy_policy
    invoke-static {p0}, Lcom/turboio/addon/OtaController;->allowQueue(Ljava/lang/Object;)Z
    move-result v0
    if-eqz v0, :ota_blocked
    :ota_end
    ${originalCall}
    return-void
    :ota_tap_blocked
    return-void
    :ota_error
    move-exception v0
    :ota_blocked
    invoke-static {p0}, Lcom/turboio/addon/OtaController;->blocked(Ljava/lang/Object;)V
    return-void
    .catch Ljava/lang/Throwable; {:ota_try .. :ota_end} :ota_error`,
  );
}

export function fileHookFor(profile, text) {
  const is115 = profile?.version === "1.1.5";
  const is110 = is115 || profile?.version === "1.1.0" || profile?.version === "1.1.1";
  const sender = is115 ? "a0" : "y";
  const is136 = profile?.version === "1.0.36";
  const is130 = profile?.version === "1.0.30";
  const is120 = profile?.version === "1.0.20";
  const is107 = profile?.version === "1.0.7";
  const header = is110
    ? ".method public final C(Ljava/io/File;Ljava/lang/String;Lkc/q;Ljava/lang/String;)Ljava/lang/String;"
    : is136
    ? ".method public final w(Ljava/io/File;Ljava/lang/String;Lxb/q;Ljava/lang/String;)Ljava/lang/String;"
    : is130
    ? ".method public final w(Ljava/io/File;Ljava/lang/String;Lmc/q;Ljava/lang/String;)Ljava/lang/String;"
    : is120
    ? ".method public final v(Ljava/io/File;Ljava/lang/String;Lwb/q;Ljava/lang/String;)Ljava/lang/String;"
    : is107
    ? ".method public final u(Ljava/io/File;Ljava/lang/String;Lk4/q;Ljava/lang/String;)Ljava/lang/String;"
    : ".method public final v(Ljava/io/File;Ljava/lang/String;LQ3/q;Ljava/lang/String;)Ljava/lang/String;";
  const originalName = is110 ? "turboioOriginal_C" : (is136 || is130) ? "turboioOriginal_w" : is107 ? "turboioOriginal_u" : "turboioOriginal_v";
  const originalCall = is110
    ? `invoke-virtual/range {p0 .. p4}, Lcom/ffalconxr/mercury/coreconnect/${sender};->turboioOriginal_C(Ljava/io/File;Ljava/lang/String;Lkc/q;Ljava/lang/String;)Ljava/lang/String;`
    : is136
    ? "invoke-virtual/range {p0 .. p4}, Lcom/ffalconxr/mercury/coreconnect/y;->turboioOriginal_w(Ljava/io/File;Ljava/lang/String;Lxb/q;Ljava/lang/String;)Ljava/lang/String;"
    : is130
    ? "invoke-virtual/range {p0 .. p4}, Lcom/ffalconxr/mercury/coreconnect/w;->turboioOriginal_w(Ljava/io/File;Ljava/lang/String;Lmc/q;Ljava/lang/String;)Ljava/lang/String;"
    : is120
    ? "invoke-virtual/range {p0 .. p4}, Lcom/ffalconxr/mercury/coreconnect/w;->turboioOriginal_v(Ljava/io/File;Ljava/lang/String;Lwb/q;Ljava/lang/String;)Ljava/lang/String;"
    : is107
    ? "invoke-virtual/range {p0 .. p4}, LY3/u;->turboioOriginal_u(Ljava/io/File;Ljava/lang/String;Lk4/q;Ljava/lang/String;)Ljava/lang/String;"
    : "invoke-virtual/range {p0 .. p4}, LE3/u;->turboioOriginal_v(Ljava/io/File;Ljava/lang/String;LQ3/q;Ljava/lang/String;)Ljava/lang/String;";

  return wrapExact(
    text,
    header,
    originalName,
    `    .locals 1
    invoke-static {}, Lcom/turboio/addon/OfficialOtaBridge;->allowFile()Z
    move-result v0
    if-eqz v0, :ota_blocked
    invoke-static {}, Lcom/turboio/addon/OfficialOtaPreparation;->enabled()Z
    move-result v0
    if-nez v0, :ota_blocked
    invoke-static {}, Lcom/turboio/addon/OtaController;->allowFile()Z
    move-result v0
    if-eqz v0, :ota_blocked
    ${originalCall}
    move-result-object v0
    return-object v0
    :ota_blocked
    new-instance v0, Ljava/lang/IllegalStateException;
    invoke-direct {v0}, Ljava/lang/IllegalStateException;-><init>()V
    throw v0`,
  );
}

export function queueHook(text) {
  return queueHookFor({ version: "1.0.5" }, text);
}

export function fileHook(text) {
  return fileHookFor({ version: "1.0.5" }, text);
}

export const LOG_CONSUME = `    :turboio_log_try
    invoke-static {p1, p2}, Lcom/turboio/addon/GlassesLog;->consume(Ljava/lang/String;Ljava/util/Map;)Z
    move-result v0
    if-eqz v0, :turboio_log_pass
    :turboio_log_end
    return-void
    :turboio_log_error
    move-exception v0
    :turboio_log_pass
    .catch Ljava/lang/Throwable; {:turboio_log_try .. :turboio_log_end} :turboio_log_error
`;

export const EVENT_GUARD = `    :ota_event_try
    invoke-static {}, Lcom/turboio/addon/OfficialOtaBridge;->enabled()Z
    move-result v0
    if-eqz v0, :ota_event_preparation
    invoke-static {p1, p2}, Lcom/turboio/addon/OfficialOtaBridge;->observe(Ljava/lang/String;Ljava/util/Map;)V
    goto :ota_event_pass
    :ota_event_preparation
    invoke-static {}, Lcom/turboio/addon/OfficialOtaPreparation;->enabled()Z
    move-result v0
    if-nez v0, :ota_event_pass
    invoke-static {p1, p2}, Lcom/turboio/addon/OtaController;->consume(Ljava/lang/String;Ljava/util/Map;)Z
    move-result v0
    if-eqz v0, :ota_event_pass
    :ota_event_end
    return-void
    :ota_event_error
    move-exception v0
    return-void
    :ota_event_pass
    .catch Ljava/lang/Throwable; {:ota_event_try .. :ota_event_end} :ota_event_error
`;
