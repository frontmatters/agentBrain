// SPDX-License-Identifier: Apache-2.0
// The words around a review list: the controls, the hand-back block and the labels of the export.
// The items themselves are the author's text in the checklist; these are only the chrome around
// them. One dictionary per language, read through textFor(lang). Add a language by adding a key,
// never by editing the code that reads it.
//
// Browser-safe: no imports, no Node APIs. build.mjs inlines this file into the page.

export const TEXT = {
  nl: {
    verdicts: ['Klopt', 'Klopt niet', 'Weet ik niet'],
    kept: 'Uw antwoorden blijven in deze browser totdat u ze verstuurt of downloadt. Er wordt niets automatisch verstuurd.',
    hint: (v) => v.length > 2
      ? `Kies per regel ${v[0]}, ${v[1]} of ${v[2]}. Een toelichting is altijd welkom, bij ${v[1]} en ${v[2]} vragen wij erom.`
      : `Kies per regel ${v[0]} of ${v[1]}. Een toelichting is altijd welkom, bij ${v[1]} vragen wij erom.`,
    count: (n, total) => `${n} van ${total} beantwoord`,
    shown: (n) => `, ${n} getoond`,
    filterLabel: 'Toon',
    filters: ['Alle', 'Nog open', 'Beantwoord'],
    note: 'Toelichting',
    addNote: 'Notitie toevoegen',
    handback: 'Klaar? Stuur uw antwoorden',
    copy: 'Kopieer als tekst',
    download: 'Download als bestand',
    mailTo: (to) => `Mail het bestand of de tekst naar ${to}.`,
    sendDefault: 'Stuur het bestand of de tekst terug naar wie u deze pagina stuurde.',
    wipe: 'Alles wissen',
    wipeSure: 'Zeker weten? Nog eens klikken',
    copied: 'De tekst is gekopieerd. U kunt hem in een e-mail plakken.',
    copyFallback: 'Kopiëren lukte niet vanzelf. De tekst staat hieronder geselecteerd; kopieer hem met Ctrl+C of Cmd+C.',
    fallbackLabel: 'Tekst om te kopiëren',
    downloaded: 'De bestanden zijn gedownload. Stuur ze terug.',
    wiped: 'Alle antwoorden zijn gewist.',
    view: 'Weergave', system: 'Systeem', light: 'Licht', dark: 'Donker',
    exportOpen: 'nog open', exportNote: 'Toelichting', exportPage: 'Pagina', exportDate: 'Datum',
    locale: 'nl-NL',
  },
  en: {
    verdicts: ['Yes', 'No', 'Unsure'],
    kept: 'Your answers stay in this browser until you send or download them. Nothing is sent automatically.',
    hint: (v) => v.length > 2
      ? `Choose ${v[0]}, ${v[1]} or ${v[2]} for each line. A note is always welcome; for ${v[1]} and ${v[2]} we ask for one.`
      : `Choose ${v[0]} or ${v[1]} for each line. A note is always welcome; for ${v[1]} we ask for one.`,
    count: (n, total) => `${n} of ${total} answered`,
    shown: (n) => `, ${n} shown`,
    filterLabel: 'Show',
    filters: ['All', 'Still open', 'Answered'],
    note: 'Note',
    addNote: 'Add a note',
    handback: 'Done? Send your answers',
    copy: 'Copy as text',
    download: 'Download as file',
    mailTo: (to) => `Mail the file or the text to ${to}.`,
    sendDefault: 'Send the file or the text back to whoever sent you this page.',
    wipe: 'Clear everything',
    wipeSure: 'Sure? Click again',
    copied: 'The text is copied. You can paste it into an email.',
    copyFallback: 'Copying did not work by itself. The text is selected below; copy it with Ctrl+C or Cmd+C.',
    fallbackLabel: 'Text to copy',
    downloaded: 'The files are downloaded. Send them back.',
    wiped: 'All answers are cleared.',
    view: 'View', system: 'System', light: 'Light', dark: 'Dark',
    exportOpen: 'open', exportNote: 'Note', exportPage: 'Page', exportDate: 'Date',
    locale: 'en-GB',
  },
};

export const textFor = (lang) => TEXT[lang] || TEXT.en;

// Verdicts are stored by position, never by label: the first confirms, the second corrects, the
// optional third is unsure. A relabelled page ("Ja, Nee") keeps every stored answer, and
// read.mjs --apply knows which marker each one gets.
export const VERDICT_KEYS = ['yes', 'no', 'unsure'];
