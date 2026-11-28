import { z } from "zod";

const col = z.string().regex(/^[A-Z]{1,3}$/);
const cellAddr = z.string().regex(/^[A-Z]{1,3}\d+$/);

// contracts/excel-template-map.md
export const templateMapSchema = z.object({
  formType: z.enum(["steel", "other"]),
  file: z.string().min(1),
  sheet: z.string().min(1),
  header: z.record(cellAddr, z.string()),
  lines: z.object({
    firstRow: z.number().int().positive(),
    capacity: z.number().int().positive(),
    templateRow: z.number().int().positive(),
    columns: z.record(z.string(), col),
    formulas: z.record(col, z.string()).default({}),
    blockColumns: z.array(col).default([]),
    regroupColumns: z.array(col).default([]),
  }),
  signatures: z.record(z.string(), cellAddr).default({}),
});

export type TemplateMap = z.infer<typeof templateMapSchema>;

export function parseTemplateMap(json: unknown): TemplateMap {
  const m = templateMapSchema.parse(json);
  const { firstRow, capacity, templateRow } = m.lines;
  if (templateRow < firstRow || templateRow >= firstRow + capacity - 1)
    throw new Error("templateRow phải nằm trong khối dòng vật tư và không phải dòng cuối");
  return m;
}
