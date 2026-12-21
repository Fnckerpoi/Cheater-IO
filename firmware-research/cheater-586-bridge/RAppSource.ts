// SDK-typed data producer. The integration test injects Node crypto and TLS.
import type { TLSSocket } from "rapp"

type Reading = { at: number, status: "running" | "completed", centiC: number, pa: number }

export function signWrite(crypto: typeof import("rapp").crypto, key: string, challenge: string, raw: string): string {
  if (!/^[0-9a-f]{32}$/.test(challenge) || !/^[0-9a-f]{32}$/.test(key) || /[\r\n]/.test(raw)) {
    throw new Error("Invalid write parameters")
  }
  const tag = crypto.createHmac("sha256", key).update(`R3-WRITE|${challenge}|${raw}`).digest("hex")
  return `${tag}|${raw}\n`
}

export function encode(sample: Reading): string {
  const { at, status, centiC, pa } = sample
  if (![at, centiC, pa].every(Number.isSafeInteger) || at < 1e12 || at >= 1e13 ||
      centiC < -4000 || centiC > 12500 || pa < 30000 || pa > 120000) throw new Error("Invalid sample")
  return `C586/1|${at}|${status}|${at}|${centiC}|${pa}\n`
}

export function replay(socket: Pick<TLSSocket, "write">): void {
  for (const data of [
    { at: 1800000000000, status: "running", centiC: 2571, pa: 101920 },
    { at: 1800000002000, status: "completed", centiC: 2603, pa: 101870 },
  ] as const) {
    if (!socket.write(encode(data))) throw new Error("Unexpected backpressure in fixture")
  }
}
