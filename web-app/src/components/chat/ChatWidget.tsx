import React, { useRef } from 'react';
import { useChat } from '../../contexts/ChatContext';
import { useStorefront } from '../../contexts/StorefrontContext';
import { ChatLauncher } from './ChatLauncher';
import { ChatPanel } from './ChatPanel';

export const ChatWidget: React.FC = () => {
  const { config } = useStorefront();
  const { isOpen, toggleChat, closeChat } = useChat();
  const launcherRef = useRef<HTMLButtonElement>(null);

  if (config?.ai_enabled === false) {
    return null;
  }

  return (
    <>
      <ChatLauncher ref={launcherRef} onClick={toggleChat} />
      {isOpen && <ChatPanel onClose={closeChat} launcherRef={launcherRef} />}
    </>
  );
};

export default ChatWidget;
