import React, { Suspense, lazy, useRef } from 'react';
import { useChat } from '../../contexts/ChatContext';
import { useStorefront } from '../../contexts/StorefrontContext';
import { ChatLauncher } from './ChatLauncher';

// The chat panel (messages, product cards, the HTML sanitiser they use) is downloaded only when
// a shopper opens the chat, not with every storefront page. Hovering or focusing the launcher
// starts the download, so the panel is usually ready by the time it is clicked.
const loadChatPanel = () => import('./ChatPanel');
const ChatPanel = lazy(() => loadChatPanel().then((module) => ({ default: module.ChatPanel })));

export const ChatWidget: React.FC = () => {
  const { config } = useStorefront();
  const { isOpen, toggleChat, closeChat } = useChat();
  const launcherRef = useRef<HTMLButtonElement>(null);

  if (config?.ai_enabled === false) {
    return null;
  }

  return (
    <>
      <ChatLauncher ref={launcherRef} onClick={toggleChat} onIntent={() => void loadChatPanel()} />
      {isOpen && (
        <Suspense fallback={<ChatPanelLoading />}>
          <ChatPanel onClose={closeChat} launcherRef={launcherRef} />
        </Suspense>
      )}
    </>
  );
};

function ChatPanelLoading() {
  return (
    <div
      role="status"
      aria-live="polite"
      className="fixed bottom-24 right-6 z-40 rounded-2xl bg-white px-4 py-3 text-sm text-neutral-600 shadow-xl border border-neutral-100"
    >
      Opening the shopping assistant…
    </div>
  );
}

export default ChatWidget;
