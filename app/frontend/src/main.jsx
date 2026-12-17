import React from "react";
import ReactDOM from "react-dom/client";
import "@fontsource-variable/inter";
// Shared styles load before App's components so each screen's own stylesheet
// (src/styles/*.css) comes later in the cascade and can refine the shared classes
import "./App.css";
import App from "./App";
import { I18nProvider } from "./i18n";
import "./styles/rtl.css";

ReactDOM.createRoot(document.getElementById("root")).render(
  <React.StrictMode>
    <I18nProvider>
      <App />
    </I18nProvider>
  </React.StrictMode>,
);
