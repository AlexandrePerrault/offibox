import fs from "fs";
import path from "path";
import type PDFDocument from "pdfkit";

/** Destinataires fixes : le formulaire public ne choisit pas les adresses. */
export const ADHESION_FORM_RECIPIENTS = [
  "offiboxcerpba@gmail.com",
  "laurence.simon@cerpba.fr",
] as const;

export const ADHESION_FORM_RECIPIENT = ADHESION_FORM_RECIPIENTS.join(", ");

const AGENCIES = new Set([
  "Aizenay",
  "Angers",
  "Angoulême",
  "Châteauroux",
  "Dinan",
  "La Ferté-Bernard",
  "Landivisiau",
  "Rennes",
  "Saint-Brieuc",
  "Saint-Symphorien",
  "Saintes",
]);

export class AdhesionFormError extends Error {
  constructor(message: string) {
    super(message);
    this.name = "AdhesionFormError";
  }
}

export type AdhesionFormInput = {
  pharmacie: string;
  mail: string;
  adresse: string;
  codePostal: string;
  ville: string;
  codeClient: string;
  agence: string;
  adherent: "Oui" | "Non";
  offre: string;
  prix: string;
  aideInstallation: boolean;
};

function clean(value: unknown, max: number): string {
  if (typeof value !== "string") return "";
  return value
    .replace(/[\u0000-\u001F\u007F]/g, " ")
    .replace(/\s+/g, " ")
    .trim()
    .slice(0, max);
}

function isEmail(value: string): boolean {
  return /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(value);
}

function offerFromRaw(raw: string, adherent: "Oui" | "Non"): string {
  if (adherent === "Non") return "—";
  const key = raw.toLowerCase();
  if (key === "access" || key.includes("access")) return "CO&PHARM ACCESS";
  if (key === "evolution" || key.includes("evolution")) return "CO&PHARM EVOLUTION";
  throw new AdhesionFormError("Choisissez une offre.");
}

function priceFor(adherent: "Oui" | "Non", offre: string): string {
  if (adherent === "Non" || offre === "CO&PHARM ACCESS") return "36 €";
  if (offre === "CO&PHARM EVOLUTION") return "29,90 €";
  return "";
}

/** Tarif après les 3 mois, même libellé que le formulaire. */
function priceAfter(adherent: "Oui" | "Non", offre: string): string {
  if (adherent === "Non" || offre === "CO&PHARM ACCESS") return "puis 49,95€ HT/mois";
  if (offre === "CO&PHARM EVOLUTION") return "puis 36€ HT/mois";
  return "";
}

function pricePromo(adherent: "Oui" | "Non", offre: string): string {
  const after = priceAfter(adherent, offre);
  return after ? `pendant 3 mois ${after}` : "pendant 3 mois";
}

export function parseAdhesionForm(raw: Record<string, unknown>): AdhesionFormInput {
  const pharmacie = clean(raw.pharmacie, 120);
  const mail = clean(raw.mail, 160).toLowerCase();
  const adresse = clean(raw.adresse, 180);
  const codePostal = clean(raw.codePostal, 5).replace(/\D/g, "");
  const ville = clean(raw.ville, 80);
  const codeClient = clean(raw.codeClient, 32);
  const agence = clean(raw.agence, 40);
  const adherentRaw = clean(raw.adherent, 8).toLowerCase();
  const cgv = raw.cgv === true || raw.cgv === "true" || raw.cgv === "acceptées";

  if (!pharmacie) throw new AdhesionFormError("Nom de la pharmacie requis.");
  if (!isEmail(mail)) throw new AdhesionFormError("Mail de contact invalide.");
  if (!adresse) throw new AdhesionFormError("Adresse requise.");
  if (!/^\d{5}$/.test(codePostal)) throw new AdhesionFormError("Code postal invalide.");
  if (!ville) throw new AdhesionFormError("Ville requise.");
  if (!codeClient) throw new AdhesionFormError("Code client CERP BA requis.");
  if (!AGENCIES.has(agence)) throw new AdhesionFormError("Agence inconnue.");
  if (adherentRaw !== "oui" && adherentRaw !== "non") {
    throw new AdhesionFormError("Indiquez si la pharmacie est adhérente CO&PHARM.");
  }
  if (!cgv) throw new AdhesionFormError("Les CGV doivent être acceptées.");

  const adherent = adherentRaw === "oui" ? "Oui" : "Non";
  const offre = offerFromRaw(clean(raw.offre, 80), adherent);
  const aideInstallation =
    raw.aideInstallation === true ||
    raw.aideInstallation === "true" ||
    raw.aideInstallation === "oui";
  return {
    pharmacie,
    mail,
    adresse,
    codePostal,
    ville,
    codeClient,
    agence,
    adherent,
    offre,
    prix: priceFor(adherent, offre),
    aideInstallation,
  };
}

export function adhesionFormLines(input: AdhesionFormInput): Array<[string, string]> {
  return [
    ["Pharmacie", input.pharmacie],
    ["Mail", input.mail],
    ["Adresse", input.adresse],
    ["Code postal", input.codePostal],
    ["Ville", input.ville],
    ["Code client CERP BA", input.codeClient],
    ["Agence", input.agence],
    ["Adhérent CO&PHARM", input.adherent],
    ["Offre", input.offre],
    ["Tarif habituel", "49,95 € /mois HT"],
    ["Prix", input.prix ? `${input.prix} /mois HT ${pricePromo(input.adherent, input.offre)}` : ""],
    ["Je souhaite une assistance à l'installation d'Offibox", input.aideInstallation ? "oui" : "non"],
    ["CGV", "acceptées"],
  ];
}

export function adhesionFormPlainText(input: AdhesionFormInput): string {
  return [
    "Formulaire d'adhésion CERP BA",
    "",
    ...adhesionFormLines(input).map(([label, value]) => `${label} : ${value}`),
  ].join("\n");
}

export function adhesionFormSubject(input: AdhesionFormInput): string {
  return `Formulaire d'adhésion CERP BA — ${input.pharmacie}`;
}

const ink = "#26383a";
const muted = "#687b7d";
const fieldBorder = "#cbdcdc";
const fieldFill = "#fbfdfd";
const tealDark = "#376d71";
const pageBg = "#f7fbfb";
const cardLine = "#d9e6e6";
const promoBg = "#c9f3f6";

function assetPath(name: string): string {
  const fromLib = path.join(__dirname, "..", "assets", name);
  if (fs.existsSync(fromLib)) return fromLib;
  return path.join(process.cwd(), "assets", name);
}

function pngSize(file: string): { w: number; h: number } {
  const buf = fs.readFileSync(file);
  return { w: buf.readUInt32BE(16), h: buf.readUInt32BE(20) };
}

/** PDFKit n’est chargé qu’à l’envoi, pas au démarrage du déploiement. */
async function loadPdfKit(): Promise<typeof PDFDocument> {
  const pdfkit = await import("pdfkit");
  const ctor = pdfkit.default ?? pdfkit;
  return ctor as typeof PDFDocument;
}

type Pdf = InstanceType<typeof PDFDocument>;

function drawField(
  doc: Pdf,
  x: number,
  y: number,
  w: number,
  label: string,
  value: string,
  tone: "normal" | "soft" = "normal",
): void {
  doc.font("Spinnaker").fontSize(10).fillColor("#455c5e").text(label, x, y, {
    width: w,
    lineBreak: false,
  });
  const boxY = y + 16;
  const boxH = 34;
  doc.roundedRect(x, boxY, w, boxH, 10).lineWidth(1).fillAndStroke(
    tone === "soft" ? "#eaf6f6" : fieldFill,
    fieldBorder,
  );
  doc.font("Spinnaker").fontSize(12).fillColor(tone === "soft" ? tealDark : ink).text(
    value || "—",
    x + 12,
    boxY + 10,
    { width: w - 24, height: boxH - 14, ellipsis: true, lineBreak: false },
  );
}

function drawChoice(doc: Pdf, x: number, y: number, checked: boolean, label: string, width: number): void {
  const box = 14;
  if (checked) {
    doc.roundedRect(x, y, box, box, 3).fill("#4f8589");
    doc.save();
    doc.moveTo(x + 3, y + 7)
      .lineTo(x + 6, y + 10.5)
      .lineTo(x + 11, y + 3.5)
      .lineWidth(1.6)
      .lineCap("round")
      .lineJoin("round")
      .strokeColor("#ffffff")
      .stroke();
    doc.restore();
  } else {
    doc.roundedRect(x, y, box, box, 3).lineWidth(1.2).strokeColor(fieldBorder).stroke();
  }
  doc.font("Spinnaker").fontSize(11).fillColor(ink).text(label, x + 22, y + 1, {
    width: width - 22,
    lineBreak: false,
  });
}

function paintText(doc: Pdf, text: string, x: number, y: number, heavy = false): number {
  doc.text(text, x, y, { lineBreak: false });
  if (heavy) doc.text(text, x + 0.45, y, { lineBreak: false });
  return doc.widthOfString(text) + (heavy ? 0.45 : 0);
}

/** PDF calqué sur la page HTML : fond clair, Spinnaker, logos, carte. */
export async function adhesionFormPdf(input: AdhesionFormInput): Promise<Buffer> {
  const PDFDocument = await loadPdfKit();
  const fontFile = assetPath("Spinnaker-Regular.ttf");
  const offiboxLogo = assetPath("logo_offibox_wordmark.png");
  const cerpLogo = assetPath("logo-cerpba.png");
  return new Promise((resolve, reject) => {
    const doc = new PDFDocument({ size: "A4", margin: 0 });
    const chunks: Buffer[] = [];
    doc.on("data", (chunk: Buffer) => chunks.push(chunk));
    doc.on("end", () => resolve(Buffer.concat(chunks)));
    doc.on("error", reject);
    doc.registerFont("Spinnaker", fontFile);

    const pageW = doc.page.width;
    const pageH = doc.page.height;
    doc.rect(0, 0, pageW, pageH).fill(pageBg);

    const logoH = 42;
    const offiboxSize = pngSize(offiboxLogo);
    const cerpSize = pngSize(cerpLogo);
    const offiboxW = logoH * (offiboxSize.w / offiboxSize.h);
    const cerpW = logoH * (cerpSize.w / cerpSize.h);
    const gap = 22;
    const logosW = offiboxW + gap + cerpW;
    let logoX = (pageW - logosW) / 2;
    const logoY = 32;
    doc.image(offiboxLogo, logoX, logoY, { height: logoH });
    logoX += offiboxW + gap;
    doc.image(cerpLogo, logoX, logoY, { height: logoH });

    doc.font("Spinnaker").fontSize(26).fillColor(ink);
    doc.text("Formulaire d'adhésion", 36, logoY + logoH + 18, {
      width: pageW - 72,
      align: "center",
    });

    const cardX = 40;
    const cardY = logoY + logoH + 58;
    const cardW = pageW - 80;
    const pad = 24;
    const colGap = 16;
    const innerW = cardW - pad * 2;
    const colW = (innerW - colGap) / 2;
    const rowStep = 64;
    const fieldsTop = cardY + pad;
    const priceCardY = fieldsTop + rowStep * 5 + 8;
    const priceCardH = 140;
    const aideY = priceCardY + priceCardH + 16;
    const cgvY = aideY + 24;
    const cardH = cgvY + 22 - cardY + pad;

    doc.save();
    doc.fillOpacity(0.1);
    doc.roundedRect(cardX, cardY + 8, cardW, cardH, 20).fill("#376d71");
    doc.restore();
    doc.fillOpacity(1);
    doc.roundedRect(cardX, cardY, cardW, cardH, 20).lineWidth(1).fillAndStroke("#ffffff", cardLine);

    const rows: Array<Array<[string, string, number, "normal" | "soft"]>> = [
      [
        ["Nom de la pharmacie", input.pharmacie, colW, "normal"],
        ["Mail de contact", input.mail, colW, "normal"],
      ],
      [["Adresse", input.adresse, innerW, "normal"]],
      [
        ["Code postal", input.codePostal, colW, "normal"],
        ["Ville", input.ville, colW, "soft"],
      ],
      [
        ["Code client CERP BA", input.codeClient, colW, "normal"],
        ["Agence", input.agence, colW, "normal"],
      ],
      [
        ["Adhérent CO&PHARM", input.adherent, colW, "normal"],
        ["Offre CO&PHARM", input.offre, colW, "normal"],
      ],
    ];

    let y = fieldsTop;
    for (const row of rows) {
      let x = cardX + pad;
      for (const [label, value, width, tone] of row) {
        drawField(doc, x, y, width, label, value, tone);
        x += width + colGap;
      }
      y += rowStep;
    }

    const priceX = cardX + pad + 16;
    const priceInner = innerW - 32;
    doc.save();
    doc.fillOpacity(0.08);
    doc.roundedRect(cardX + pad, priceCardY + 4, innerW, priceCardH, 16).fill("#376d71");
    doc.restore();
    doc.fillOpacity(1);
    doc.roundedRect(cardX + pad, priceCardY, innerW, priceCardH, 16)
      .lineWidth(1)
      .fillAndStroke("#ffffff", "#e4ecec");

    doc.font("Spinnaker").fontSize(9).fillColor(muted).text("5 LICENCES", priceX, priceCardY + 14, {
      width: priceInner,
      characterSpacing: 1.2,
      lineBreak: false,
    });

    const lineY = priceCardY + 36;
    doc.font("Spinnaker").fontSize(18).fillColor("#4e6468");
    const struck = "49,95 €";
    const struckW = paintText(doc, struck, priceX, lineY, true);
    const strikeY = lineY + 10;
    doc.save();
    doc.moveTo(priceX, strikeY).lineTo(priceX + struckW, strikeY).lineWidth(1.5).strokeColor("#4e6468").stroke();
    doc.restore();

    doc.font("Spinnaker").fontSize(11).fillColor(muted);
    const unitW = doc.widthOfString("/mois HT");
    doc.text("/mois HT", priceX + struckW + 6, lineY + 5, { lineBreak: false });

    const price = input.prix || "";
    doc.font("Spinnaker").fontSize(16);
    const pillW = Math.max(72, doc.widthOfString(price) + 22);
    const pillH = 30;
    const pillX = priceX + struckW + unitW + 22;
    const pillY = lineY - 6;
    doc.roundedRect(pillX, pillY + 3, pillW, pillH, 10).fill("#2c5558");
    const grad = doc.linearGradient(pillX, pillY, pillX, pillY + pillH);
    grad.stop(0, "#7eb4b6").stop(1, "#3f7276");
    doc.roundedRect(pillX, pillY, pillW, pillH, 10).fill(grad);
    doc.fillColor("#ffffff").font("Spinnaker").fontSize(16);
    paintText(doc, price, pillX + (pillW - doc.widthOfString(price)) / 2, pillY + 7, true);

    const afterPill = pillX + pillW + 8;
    doc.font("Spinnaker").fontSize(11).fillColor(muted).text("/mois HT", afterPill, lineY + 5, {
      lineBreak: false,
    });
    const badge = pricePromo(input.adherent, input.offre);
    doc.font("Spinnaker").fontSize(11);
    const badgeW = Math.min(doc.widthOfString(badge) + 18, priceInner);
    const badgeH = 20;
    const badgeX = priceX;
    const badgeY = lineY + 32;
    doc.roundedRect(badgeX, badgeY, badgeW, badgeH, 10).fill(promoBg);
    doc.fillColor(tealDark).text(badge, badgeX, badgeY + 4, {
      width: badgeW,
      align: "center",
      lineBreak: false,
    });

    doc.font("Spinnaker").fontSize(11).fillColor("#000000").text(
      "Sans engagement de durée.",
      priceX,
      priceCardY + 100,
      { width: priceInner },
    );
    doc.fillColor(muted).text(
      "Prélèvement mensuel sur votre relevé CERP BA.",
      priceX,
      priceCardY + 116,
      { width: priceInner },
    );

    drawChoice(
      doc,
      cardX + pad,
      aideY,
      input.aideInstallation,
      "Je souhaite une assistance à l'installation d'Offibox",
      innerW,
    );
    drawChoice(
      doc,
      cardX + pad,
      cgvY,
      true,
      "Conditions générales de vente acceptées",
      innerW,
    );

    doc.end();
  });
}
