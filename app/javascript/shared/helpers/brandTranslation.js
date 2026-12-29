// Replaces the upstream product name in every translated string with the installation name,
// so locale files stay untouched and upstream merges stay clean.
export const brandTranslation = message => {
  const name = window.globalConfig?.INSTALLATION_NAME;
  if (!name || name === 'Chatwoot' || typeof message !== 'string') return message;
  return message.replace(/chatwoot/gi, name);
};
