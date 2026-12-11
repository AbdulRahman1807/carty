import js from '@eslint/js';
import globals from 'globals';
import reactHooks from 'eslint-plugin-react-hooks';
import reactRefresh from 'eslint-plugin-react-refresh';
import tseslint from 'typescript-eslint';

export default tseslint.config(
  { ignores: ['dist', 'build', '.react-router'] },
  {
    extends: [js.configs.recommended, ...tseslint.configs.recommended],
    files: ['**/*.{ts,tsx}'],
    languageOptions: {
      ecmaVersion: 2020,
      globals: globals.browser,
    },
    plugins: {
      'react-hooks': reactHooks,
      'react-refresh': reactRefresh,
    },
    rules: {
      ...reactHooks.configs.recommended.rules,
      // A leading underscore marks a value that is deliberately unused (a destructured field
      // being dropped, an unused callback argument).
      '@typescript-eslint/no-unused-vars': ['error', { argsIgnorePattern: '^_', varsIgnorePattern: '^_', ignoreRestSiblings: true }],
      // Flags the components that have grown too big to follow (a warning: it doesn't fail lint).
      // Split them the way Checkout and Profile are: rules in lib/, state in hooks, parts as components.
      'max-lines-per-function': ['warn', { max: 300, skipBlankLines: true, skipComments: true }],
      // Route modules export loader, meta and the like next to their component (React Router).
      'react-refresh/only-export-components': [
        'warn',
        {
          allowConstantExport: true,
          allowExportNames: ['meta', 'links', 'headers', 'loader', 'clientLoader', 'action', 'clientAction',
            'ErrorBoundary', 'HydrateFallback', 'Layout', 'handle', 'shouldRevalidate'],
        },
      ],
    },
  },
  // The unit tests (tests/*.test.mjs) and the e2e helpers written in plain JavaScript.
  {
    extends: [js.configs.recommended],
    files: ['**/*.mjs'],
    languageOptions: {
      ecmaVersion: 2022,
      sourceType: 'module',
      globals: { ...globals.node, ...globals.browser },
    },
    rules: {
      'no-unused-vars': ['error', { argsIgnorePattern: '^_', varsIgnorePattern: '^_', ignoreRestSiblings: true }],
    },
  }
);
