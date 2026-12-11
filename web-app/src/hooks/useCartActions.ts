import { useState } from 'react';
import { toast } from 'react-toastify/unstyled';
import { useCart } from '../contexts/useCart';
import { getWishlist, toggleWishlistItem } from '../utils/wishlist';
import { cartService } from '../services/cartService';
import { apiErrorMessage } from '../utils/apiError';
import { unavailableLineIds } from '../lib/cart';

/**
 * What the cart page does to its lines: change a quantity, remove one (after asking), move one to
 * the wishlist, remove the unavailable ones, and accept changed prices. While a guest cart is
 * being merged into the account, changes that take items away wait.
 */
export function useCartActions() {
  const { items, refreshCart, updateQuantity, removeFromCart, isMigrationPending } = useCart();
  const [removingId, setRemovingId] = useState<number | null>(null);
  const [updatingId, setUpdatingId] = useState<number | null>(null);
  const [isConfirmModalOpen, setIsConfirmModalOpen] = useState(false);
  const [itemToRemove, setItemToRemove] = useState<{ id: number, name: string } | null>(null);
  const [isAcknowledgingPrices, setIsAcknowledgingPrices] = useState(false);

  const handleAcknowledgePrices = async () => {
    try {
      setIsAcknowledgingPrices(true);
      await cartService.acknowledgePrices();
      await refreshCart();
      toast.success('Updated prices acknowledged');
    } catch (err: unknown) {
      toast.error(apiErrorMessage(err, 'Failed to acknowledge updated prices'));
    } finally {
      setIsAcknowledgingPrices(false);
    }
  };

  const handleRemoveUnavailable = async () => {
    if (isMigrationPending) {
      toast.info('Cart synchronization in progress. Please wait a moment.');
      return;
    }
    try {
      for (const id of unavailableLineIds(items)) {
        await removeFromCart(id);
      }
      toast.success('Removed unavailable items from cart');
    } catch (err: unknown) {
      toast.error(apiErrorMessage(err, "Couldn't remove the unavailable items. Please try again."));
    }
  };

  const handleRemove = (itemId: number, name: string) => {
    if (isMigrationPending) {
      toast.info('Cart synchronization in progress. Please wait a moment.');
      return;
    }
    setItemToRemove({ id: itemId, name });
    setIsConfirmModalOpen(true);
  };

  const confirmRemove = async () => {
    if (!itemToRemove) return;

    const { id: itemId, name } = itemToRemove;
    setRemovingId(itemId);
    setIsConfirmModalOpen(false);

    try {
      await removeFromCart(itemId);
      toast.success(`${name} removed from cart`);
    } catch {
      toast.error('Failed to remove item. Please try again.');
    } finally {
      setRemovingId(null);
    }
  };

  const cancelRemove = () => {
    setIsConfirmModalOpen(false);
    setItemToRemove(null);
  };

  // Saves the product to the wishlist, and only then takes the line out of the cart, so a failure loses nothing.
  const moveToWishlist = async (itemId: number, productId: number) => {
    if (isMigrationPending) {
      toast.info('Cart synchronization in progress. Please wait a moment.');
      return;
    }
    setRemovingId(itemId);
    try {
      // Toggling a product that is already saved would remove it.
      if (!getWishlist().has(String(productId))) await toggleWishlistItem(String(productId));
    } catch {
      toast.error('Could not save it to your wishlist. It is still in your cart.');
      setRemovingId(null);
      return;
    }
    try {
      await removeFromCart(itemId);
      toast.success('Moved to your wishlist');
    } catch {
      toast.error('Saved to your wishlist, but it could not be taken out of your cart.');
    } finally {
      setRemovingId(null);
    }
  };

  const handleQtyUpdate = async (itemId: number, newQty: number) => {
    if (newQty < 1) return;
    const currentItem = items.find(i => i.id === itemId);
    if (currentItem && newQty < currentItem.quantity && isMigrationPending) {
      toast.info('Cart synchronization in progress. Please wait a moment.');
      return;
    }

    setUpdatingId(itemId);

    try {
      await updateQuantity(itemId, newQty);
    } catch {
      toast.error('Failed to update quantity.');
    } finally {
      setUpdatingId(null);
    }
  };

  return {
    removingId, updatingId, isConfirmModalOpen, itemToRemove, isAcknowledgingPrices,
    handleAcknowledgePrices, handleRemoveUnavailable, handleRemove, confirmRemove, cancelRemove,
    moveToWishlist, handleQtyUpdate,
  };
}
