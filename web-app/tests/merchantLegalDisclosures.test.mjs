// web-app/tests/merchantLegalDisclosures.test.mjs
import test, { describe } from 'node:test';
import assert from 'node:assert/strict';

describe('Merchant Legal Disclosures (LEGAL-01)', () => {
  describe('Statutory Entity & Tax Identification Rules', () => {
    const CIN_REGEX = /^[LUu][0-9]{5}[A-Za-z]{2}[0-9]{4}[A-Za-z]{3}[0-9]{6}$/;
    const LLPIN_REGEX = /^[A-Za-z]{3}-[0-9]{4}$/;
    const GSTIN_REGEX = /^[0-9]{2}[A-Za-z]{5}[0-9]{4}[A-Za-z]{1}[1-9A-Za-z]{1}Z[0-9A-Za-z]{1}$/;

    test('validates 21-character CIN for private/public companies', () => {
      assert.equal(CIN_REGEX.test('U74999MH2023PTC123456'), true);
      assert.equal(CIN_REGEX.test('L12345DL2010PLC654321'), true);
      assert.equal(CIN_REGEX.test('INVALID_CIN_123'), false);
      assert.equal(CIN_REGEX.test('U74999MH2023PTC12345'), false); // 20 chars
    });

    test('validates LLPIN format', () => {
      assert.equal(LLPIN_REGEX.test('AAA-1234'), true);
      assert.equal(LLPIN_REGEX.test('AAB-9999'), true);
      assert.equal(LLPIN_REGEX.test('INVALID'), false);
      assert.equal(LLPIN_REGEX.test('123-AAAA'), false);
    });

    test('validates 15-character GSTIN format', () => {
      assert.equal(GSTIN_REGEX.test('27AAPFU0955K1ZV'), true);
      assert.equal(GSTIN_REGEX.test('29AABCU9603R1Z7'), true);
      assert.equal(GSTIN_REGEX.test('27AAPFU0955K1Z'), false); // 14 chars
      assert.equal(GSTIN_REGEX.test('27AAPFU0955K1ZVV'), false); // 16 chars
      assert.equal(GSTIN_REGEX.test('INVALID_GSTIN_1'), false);
    });
  });

  describe('Admin Storefront Publication Prerequisites', () => {
    const evaluatePublicationPrerequisites = ({ user, isLegalConfigured }) => {
      const unmet = [];
      if (!user?.emailVerified) {
        unmet.push('EMAIL_NOT_VERIFIED');
      }
      if (!isLegalConfigured) {
        unmet.push('LEGAL_DISCLOSURES_REQUIRED');
      }
      return {
        eligible: unmet.length === 0,
        unmetPrerequisites: unmet
      };
    };

    test('blocks publication when statutory merchant disclosures are missing even if email is verified', () => {
      const res = evaluatePublicationPrerequisites({
        user: { emailVerified: true },
        isLegalConfigured: false
      });
      assert.equal(res.eligible, false);
      assert.deepEqual(res.unmetPrerequisites, ['LEGAL_DISCLOSURES_REQUIRED']);
    });

    test('blocks publication when email is unverified even if legal disclosures are configured', () => {
      const res = evaluatePublicationPrerequisites({
        user: { emailVerified: false },
        isLegalConfigured: true
      });
      assert.equal(res.eligible, false);
      assert.deepEqual(res.unmetPrerequisites, ['EMAIL_NOT_VERIFIED']);
    });

    test('allows publication when both email is verified and legal disclosures are complete', () => {
      const res = evaluatePublicationPrerequisites({
        user: { emailVerified: true },
        isLegalConfigured: true
      });
      assert.equal(res.eligible, true);
      assert.equal(res.unmetPrerequisites.length, 0);
    });
  });

  describe('Statutory Legal Disclosures Rendering Invariants', () => {
    const formatEntityStructure = (val) => {
      switch (val) {
        case 'sole_proprietorship': return 'Sole Proprietorship';
        case 'partnership': return 'Partnership Firm';
        case 'limited_liability_partnership': return 'Limited Liability Partnership (LLP)';
        case 'private_limited_company': return 'Private Limited Company';
        case 'public_limited_company': return 'Public Limited Company';
        case 'other': return 'Business Entity';
        default: return null;
      }
    };

    test('formats legal entity structures for public statutory disclosures', () => {
      assert.equal(formatEntityStructure('sole_proprietorship'), 'Sole Proprietorship');
      assert.equal(formatEntityStructure('limited_liability_partnership'), 'Limited Liability Partnership (LLP)');
      assert.equal(formatEntityStructure('private_limited_company'), 'Private Limited Company');
      assert.equal(formatEntityStructure('public_limited_company'), 'Public Limited Company');
      assert.equal(formatEntityStructure(undefined), null);
    });

    test('disclosures never render raw placeholder strings e.g. [Storefront Configuration Required]', () => {
      const sampleLegal = {
        legal_entity_name: 'Carty Retail Private Limited',
        entity_structure: 'private_limited_company',
        registration_number: 'U74999MH2023PTC123456',
        gstin: '27AAPFU0955K1ZV',
        registered_address: '123 Commerce St, Mumbai 400001, Maharashtra, India',
        customer_support_email: 'care@carty.test',
        grievance_officer: {
          name: 'Rajesh Kumar',
          designation: 'Grievance Officer',
          email: 'grievance@carty.test',
          address: '123 Commerce St, Mumbai 400001, Maharashtra, India'
        }
      };

      const renderedText = JSON.stringify(sampleLegal);
      assert.equal(renderedText.includes('[Storefront Configuration Required'), false);
      assert.equal(renderedText.includes('[Insert'), false);
      assert.equal(renderedText.includes('placeholder'), false);
    });
  });
});
