export interface Currency { code: string; symbol: string; decimals: number; name: string }

export const CURRENCIES: Currency[] = [
  { code: 'NPR', symbol: 'रू', decimals: 2, name: 'Nepalese Rupee' },
  { code: 'INR', symbol: '₹', decimals: 2, name: 'Indian Rupee' },
  { code: 'USD', symbol: '$', decimals: 2, name: 'US Dollar' },
  { code: 'EUR', symbol: '€', decimals: 2, name: 'Euro' },
  { code: 'GBP', symbol: '£', decimals: 2, name: 'British Pound' },
  { code: 'AUD', symbol: 'A$', decimals: 2, name: 'Australian Dollar' },
  { code: 'CAD', symbol: 'C$', decimals: 2, name: 'Canadian Dollar' },
  { code: 'JPY', symbol: '¥', decimals: 0, name: 'Japanese Yen' },
  { code: 'CNY', symbol: 'CN¥', decimals: 2, name: 'Chinese Yuan' },
  { code: 'AED', symbol: 'د.إ', decimals: 2, name: 'UAE Dirham' },
  { code: 'SGD', symbol: 'S$', decimals: 2, name: 'Singapore Dollar' },
  { code: 'MYR', symbol: 'RM', decimals: 2, name: 'Malaysian Ringgit' },
  { code: 'BDT', symbol: '৳', decimals: 2, name: 'Bangladeshi Taka' },
  { code: 'PKR', symbol: 'Rs', decimals: 2, name: 'Pakistani Rupee' },
  { code: 'LKR', symbol: 'Rs', decimals: 2, name: 'Sri Lankan Rupee' },
  { code: 'THB', symbol: '฿', decimals: 2, name: 'Thai Baht' },
  { code: 'KRW', symbol: '₩', decimals: 0, name: 'South Korean Won' },
  { code: 'CHF', symbol: 'CHF', decimals: 2, name: 'Swiss Franc' },
  { code: 'SEK', symbol: 'kr', decimals: 2, name: 'Swedish Krona' },
  { code: 'NZD', symbol: 'NZ$', decimals: 2, name: 'New Zealand Dollar' },
  { code: 'ZAR', symbol: 'R', decimals: 2, name: 'South African Rand' },
  { code: 'BRL', symbol: 'R$', decimals: 2, name: 'Brazilian Real' },
];

export const CURRENCY_CODES = CURRENCIES.map((c) => c.code);
