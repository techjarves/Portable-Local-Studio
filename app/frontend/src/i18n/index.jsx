// Interface language support: English (default) and Arabic in a Saudi voice.
//
// Strings are keyed by their English text, so components stay readable:
//   const { t } = useI18n();
//   t("Image models")                      -> "موديلات الصور"
//   t("Loaded {name}", { name: "x" })      -> placeholders work in both languages
// A string with no Arabic entry falls back to English, so a missing translation never breaks a screen.
// Arabic strings live in ./ar/*.js, one file per screen, merged below.
import { createContext, useCallback, useContext, useEffect, useMemo, useState } from "react";
import common from "./ar/common";
import sidebar from "./ar/sidebar";
import images from "./ar/images";
import chat from "./ar/chat";
import models from "./ar/models";
import settings from "./ar/settings";
import speech from "./ar/speech";
import voice from "./ar/voice";

const AR = { ...common, ...sidebar, ...images, ...chat, ...models, ...settings, ...speech, ...voice };

export const LANGUAGES = [
  { id: "en", label: "English", nativeLabel: "English", dir: "ltr" },
  { id: "ar", label: "Arabic (Saudi)", nativeLabel: "العربية (سعودي)", dir: "rtl" },
];

const LANGUAGE_KEY = "uiLanguage";

function readLanguage() {
  // ?lang=ar / ?lang=en in the address opens the app in that language (and remembers it)
  const fromUrl = new URLSearchParams(window.location.search).get("lang");
  if (LANGUAGES.some((lang) => lang.id === fromUrl)) return fromUrl;
  try {
    const saved = localStorage.getItem(LANGUAGE_KEY);
    if (LANGUAGES.some((lang) => lang.id === saved)) return saved;
  } catch {
    // localStorage can be unavailable in private windows
  }
  return (navigator.language || "").toLowerCase().startsWith("ar") ? "ar" : "en";
}

function interpolate(text, vars) {
  if (!vars) return text;
  return text.replace(/\{(\w+)\}/g, (match, key) => (vars[key] === undefined || vars[key] === null ? match : String(vars[key])));
}

// Usable outside React (services, plain helpers): reads the language the provider last set
let currentLanguage = readLanguage();

export function translate(text, vars, lang = currentLanguage) {
  if (typeof text !== "string") return text;
  const source = lang === "ar" ? (AR[text] ?? text) : text;
  return interpolate(source, vars);
}

const I18nContext = createContext({
  lang: "en",
  dir: "ltr",
  setLang: () => {},
  t: (text, vars) => interpolate(text, vars),
});

export function I18nProvider({ children }) {
  const [lang, setLangState] = useState(readLanguage);
  const dir = LANGUAGES.find((item) => item.id === lang)?.dir || "ltr";
  currentLanguage = lang;

  useEffect(() => {
    document.documentElement.lang = lang === "ar" ? "ar-SA" : "en";
    document.documentElement.dir = dir;
    try {
      localStorage.setItem(LANGUAGE_KEY, lang);
    } catch {
      // ignore
    }
  }, [lang, dir]);

  const setLang = useCallback((next) => {
    if (LANGUAGES.some((item) => item.id === next)) setLangState(next);
  }, []);

  const t = useCallback((text, vars) => translate(text, vars, lang), [lang]);

  const value = useMemo(() => ({ lang, dir, setLang, t }), [lang, dir, setLang, t]);
  return <I18nContext.Provider value={value}>{children}</I18nContext.Provider>;
}

export function useI18n() {
  return useContext(I18nContext);
}

// Numbers and dates in the active language (Arabic keeps Western digits, as most Saudi apps do)
export function formatNumber(value, options) {
  return new Intl.NumberFormat(currentLanguage === "ar" ? "ar-SA-u-nu-latn" : "en-US", options).format(value);
}

export function formatDate(value, options) {
  return new Intl.DateTimeFormat(currentLanguage === "ar" ? "ar-SA-u-nu-latn-ca-gregory" : "en-US", options).format(new Date(value));
}
