// Quy đổi thép: kg = số cây × chiều dài cây (m) × đơn trọng (kg/m), làm tròn đến kg
// (giống công thức =ROUND(H*$E*$D,0) trong mẫu Thép).

export function kgFromBars(bars: number | null, lengthM: number | null, unitWeight: number | null): number | null {
  if (bars == null || lengthM == null || unitWeight == null) return null;
  if (bars < 0 || lengthM <= 0 || unitWeight <= 0) throw new Error("Số cây, chiều dài và đơn trọng phải dương");
  return Math.round(bars * lengthM * unitWeight);
}

/** Tỉ lệ % luỹ kế so với SL thiết kế (tấn). */
export function cumulativeRatio(cumulativeKg: number, designTonnes: number | null): number | null {
  if (!designTonnes) return null;
  return cumulativeKg / (designTonnes * 1000);
}
