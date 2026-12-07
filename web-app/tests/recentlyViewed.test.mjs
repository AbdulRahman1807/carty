import { describe, it, before, beforeEach } from 'node:test';
import assert from 'node:assert';
import { JSDOM } from 'jsdom';

const dom = new JSDOM('<!DOCTYPE html><html><body></body></html>', { url: 'http://127.0.0.1:5173/' });
globalThis.window = dom.window;
globalThis.localStorage = dom.window.localStorage;

describe('Recently viewed products', () => {
    let list;

    before(async () => {
        list = await import('../src/utils/recentlyViewed.ts');
    });

    beforeEach(() => localStorage.clear());

    it('starts empty', () => {
        assert.deepStrictEqual(list.getRecentlyViewed(), []);
    });

    it('puts the latest product first and lists each once', () => {
        list.recordRecentlyViewed(1);
        list.recordRecentlyViewed('2');
        list.recordRecentlyViewed(3);
        list.recordRecentlyViewed(1);
        assert.deepStrictEqual(list.getRecentlyViewed(), ['1', '3', '2']);
    });

    it('keeps only the latest twelve', () => {
        for (let id = 1; id <= 15; id += 1) list.recordRecentlyViewed(id);
        const kept = list.getRecentlyViewed();
        assert.strictEqual(kept.length, list.RECENTLY_VIEWED_LIMIT);
        assert.strictEqual(kept[0], '15');
        assert.strictEqual(kept.at(-1), '4');
    });

    it('ignores what is stored there that is not a list of ids', () => {
        localStorage.setItem('recently_viewed', '{not json');
        assert.deepStrictEqual(list.getRecentlyViewed(), []);
        localStorage.setItem('recently_viewed', '{"a":1}');
        assert.deepStrictEqual(list.getRecentlyViewed(), []);
        localStorage.setItem('recently_viewed', JSON.stringify([4, 'x', null, '7', '1; drop', -3]));
        assert.deepStrictEqual(list.getRecentlyViewed(), ['4', '7']);
    });

    it('forgets everything when cleared', () => {
        list.recordRecentlyViewed(1);
        list.clearRecentlyViewed();
        assert.deepStrictEqual(list.getRecentlyViewed(), []);
    });
});
