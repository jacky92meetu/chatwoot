export const DEFAULT_TEST_PHONE = '+60123456789';

// Creates a valid-looking E.164 test number that is different from the seeded
// sample, so create-style APIs with a unique phone constraint can be retried.
export const generateTestPhone = () => {
  let phone = DEFAULT_TEST_PHONE;
  while (phone === DEFAULT_TEST_PHONE) {
    const suffix = String(Math.floor(Math.random() * 100_000_000)).padStart(
      8,
      '0'
    );
    phone = `+601${suffix}`;
  }
  return phone;
};
