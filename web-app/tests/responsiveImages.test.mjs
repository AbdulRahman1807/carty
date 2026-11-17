// web-app/tests/responsiveImages.test.mjs
import test, { describe } from 'node:test';
import assert from 'node:assert/strict';
import { firstImage, pictureSources, thumbnailUrl, toImageData } from '../src/utils/images.ts';

const apiImage = {
  id: 7,
  url: '/img/1280.jpg',
  thumbnail_url: '/img/320.webp',
  width: 2400,
  height: 1600,
  srcset: { avif: '/a/320 320w, /a/640 640w', webp: '/w/320 320w, /w/640 640w', fallback: '/j/640 640w' },
};

describe('Responsive images from the API', () => {
  test('a picture offers AVIF before WebP, and leaves the fallback to <img>', () => {
    assert.deepEqual(pictureSources(apiImage), [
      { type: 'image/avif', srcSet: '/a/320 320w, /a/640 640w' },
      { type: 'image/webp', srcSet: '/w/320 320w, /w/640 640w' },
    ]);
  });

  test('without AVIF (or for a plain URL) only the available sources are listed', () => {
    assert.deepEqual(pictureSources({ ...apiImage, srcset: { webp: '/w/320 320w' } }).map((s) => s.type), ['image/webp']);
    assert.deepEqual(pictureSources(toImageData('https://cdn.example/old.jpg')), []);
  });

  test('plain URLs, missing images and objects without a url are normalised', () => {
    assert.deepEqual(toImageData('https://cdn.example/old.jpg'), { url: 'https://cdn.example/old.jpg' });
    assert.equal(toImageData(''), null);
    assert.equal(toImageData(null), null);
    assert.equal(toImageData({ url: '' }), null);
  });

  test('the first usable image is picked from a product list', () => {
    assert.equal(firstImage([null, '', apiImage]), apiImage);
    assert.equal(firstImage(undefined), null);
  });

  test('thumbnails use the small version, or the default URL when there is none', () => {
    assert.equal(thumbnailUrl(apiImage), '/img/320.webp');
    assert.equal(thumbnailUrl('https://cdn.example/old.jpg'), 'https://cdn.example/old.jpg');
    assert.equal(thumbnailUrl(undefined), undefined);
  });
});
