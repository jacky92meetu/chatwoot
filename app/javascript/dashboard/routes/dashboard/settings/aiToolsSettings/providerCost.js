// Provider costs arrive in USD; `currency` is the system currency sent with them by the API.
export const formatProviderCost = (usd, currency) => {
  const { symbol = '$', usd_rate: rate = 1 } = currency || {};
  return `${symbol}${(Number(usd || 0) * rate).toFixed(5)}`;
};
