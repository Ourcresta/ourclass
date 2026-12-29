import { describe, expect, it } from 'vitest';
import { DEFAULT_BRAND } from '@/lib/brand/brand-config';

describe('DEFAULT_BRAND (single-brand build)', () => {
  it('uses the OurClass product identity for full chrome', () => {
    expect(DEFAULT_BRAND.productName).toBe('OurClass');
    expect(DEFAULT_BRAND.shortName).toBe('OurClass');
    expect(DEFAULT_BRAND.markSrc).toBe('/ourclass-mark.png');
    expect(DEFAULT_BRAND.themeColor).toBe('#17365b');
  });

  it('marks its horizontal logo as already containing the wordmark', () => {
    expect(DEFAULT_BRAND.logoHasWordmark).toBe(true);
    expect(DEFAULT_BRAND.logoSrc).toBe('/ourclass-logo.png');
  });
});
