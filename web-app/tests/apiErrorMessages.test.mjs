// The toasts for a failed admin save: one per problem the API lists, and a sentence is never split.
import { describe, it } from 'node:test';
import assert from 'node:assert/strict';

const { apiErrorMessages } = await import('../src/utils/apiError.ts');

describe('apiErrorMessages', () => {
    it('keeps a message that contains commas whole', () => {
        const message = 'Images failed file validation: Only JPEG, PNG, GIF, WebP and AVIF images are allowed.';
        const rejection = { success: false, status: 422, message, error: { success: false, error: [message] } };
        assert.deepEqual(apiErrorMessages(rejection, 'Validation failed'), [message]);
    });

    it('gives one message per problem the API lists', () => {
        const rejection = {
            success: false,
            message: "Name can't be blank, Price must be greater than 0",
            error: { success: false, error: ["Name can't be blank", 'Price must be greater than 0'] },
        };
        assert.deepEqual(apiErrorMessages(rejection, 'Validation failed'), ["Name can't be blank", 'Price must be greater than 0']);
    });

    it('falls back to the single message or the fallback', () => {
        assert.deepEqual(apiErrorMessages({ message: 'Not allowed, sorry', error: { error: 'Not allowed, sorry' } }, 'x'), ['Not allowed, sorry']);
        assert.deepEqual(apiErrorMessages(null, 'Validation failed'), ['Validation failed']);
    });
});
