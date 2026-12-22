import { describe, expect, it } from 'vitest';
import { DEFAULT_TEST_PHONE, generateTestPhone } from './playgroundPhone';

describe('generateTestPhone', () => {
  it('returns a different valid E.164-style test number', () => {
    const phone = generateTestPhone();

    expect(phone).toMatch(/^\+601\d{8}$/);
    expect(phone).not.toBe(DEFAULT_TEST_PHONE);
  });

  it('does not return the seeded number across repeated calls', () => {
    const numbers = Array.from({ length: 20 }, generateTestPhone);

    expect(numbers.every(phone => phone !== DEFAULT_TEST_PHONE)).toBe(true);
  });
});
