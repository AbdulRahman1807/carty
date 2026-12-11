import { Heart, MapPin, Package, Truck } from 'lucide-react';
import { useStorefront } from '../../contexts/useStorefront';
import { formatMoney } from '../../lib/money';
import { freeShippingThreshold } from '../../lib/policies';

interface AuthSidePanelProps {
    /** One line under the store's name, e.g. what signing in is for. */
    intro: string;
}

/**
 * The store's side of the sign-in and register pages (wide screens only): its name and tagline in
 * its own colours, and what an account actually does here. Nothing in it is made up: no customer
 * counts or features the store doesn't have; free shipping appears only when the store offers it.
 */
export default function AuthSidePanel({ intro }: AuthSidePanelProps) {
    const { config } = useStorefront();
    const freeShippingOver = freeShippingThreshold(config.policies);

    const benefits = [
        { icon: Package, title: 'Your orders in one place', text: 'See every order and follow it from payment to delivery.' },
        { icon: MapPin, title: 'Faster checkout', text: 'Save your delivery addresses for next time.' },
        { icon: Heart, title: 'Your wishlist', text: 'Keep the products you like and come back to them later.' },
    ];
    if (freeShippingOver !== null) {
        benefits.push({ icon: Truck, title: 'Free shipping', text: `On orders over ${formatMoney(freeShippingOver)}.` });
    }

    return (
        <div className="hidden lg:flex flex-1 relative overflow-hidden bg-gradient-to-br from-neutral-900 via-primary-950 to-neutral-900">
            <div className="absolute -top-32 -right-32 w-[500px] h-[500px] bg-primary-600/20 rounded-full blur-3xl pointer-events-none" />
            <div className="relative z-10 flex flex-col justify-center px-14 text-white">
                <h2 className="text-5xl font-bold leading-tight mb-4 text-white">{config.store_name}</h2>
                {config.tagline && <p className="text-lg text-neutral-300 mb-2 max-w-sm">{config.tagline}</p>}
                <p className="text-neutral-400 leading-relaxed mb-10 max-w-sm">{intro}</p>

                <ul className="space-y-5">
                    {benefits.map(({ icon: Icon, title, text }) => (
                        <li key={title} className="flex items-start gap-4">
                            <div className="w-10 h-10 bg-primary-500/20 border border-primary-500/30 rounded-xl flex items-center justify-center flex-shrink-0">
                                <Icon className="w-5 h-5 text-primary-200" aria-hidden="true" />
                            </div>
                            <div>
                                <h3 className="font-bold text-sm mb-0.5 text-white">{title}</h3>
                                <p className="text-neutral-400 text-sm">{text}</p>
                            </div>
                        </li>
                    ))}
                </ul>
            </div>
        </div>
    );
}
