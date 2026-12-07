import type { PinPlace } from '../services/addressMetadataService';

/**
 * What an address form shows for the state and city after India Post's directory is read for the
 * PIN. Only empty fields are filled: a state the customer chose is never changed, and the city is
 * filled only when it belongs to that state.
 */
export function fillFromPin(current: { state: string; city: string }, place: PinPlace): { state: string; city: string } {
  const state = current.state || place.state || '';
  const cityFits = place.city && (!current.state || current.state === place.state);
  const city = current.city || (cityFits ? place.city : '') || '';
  return { state, city };
}
