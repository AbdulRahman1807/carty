import { useEffect, useMemo, useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { AlertCircle, MapPin, Package, Search, Trash2, User as UserIcon } from "lucide-react";
import Modal from "../ui/Modal";
import Button from "../ui/Button";
import UserAPI, { type User } from "../../api/users";
import { StaffOrderAPI, addressSnapshot, type CustomerAddress, type StaffOrderPayload, type TypedAddress } from "../../api/staffOrders";
import { productService } from "../../services/productService";
import { orderService } from "../../services/orderService";
import { addressMetadataService } from "../../services/addressMetadataService";
import { useDebouncedValue } from "../../hooks/useDebouncedValue";
import { useNumberDraft } from "../../hooks/useNumberDraft";
import { formatMoney, toPaise, type Money } from "../../lib/money";
import { includedGstNote } from "../../utils/tax";
import type { Product } from "../../types/product";

/**
 * The store team creates an order for a customer (a phone or WhatsApp order, say), like a
 * Shopify draft order: choose the customer, where to deliver and what they're buying. The
 * server prices it (the same quote checkout uses) and, once created, takes the items out of
 * stock. The customer is emailed a link to pay online, or, when the store offers cash on
 * delivery and the order qualifies, it is confirmed at once and paid to the courier. The team
 * never sets prices or status, and never records a payment by hand.
 */

interface SellableVariant {
    id: number;
    name: string;
    price: Money;
    stock: number;
}

/** A line's quantity: it can be cleared and retyped, and settles between 1 and what is in stock when left. */
function QuantityInput({ quantity, max, onChange, className }: { quantity: number; max: number; onChange: (quantity: number) => void; className: string }) {
    const draft = useNumberDraft(quantity, onChange, { min: 1, max, integer: true });
    return <input type="number" min={1} max={max} aria-label="Quantity" className={className} {...draft} />;
}

interface Line {
    productId: number;
    productName: string;
    variants: SellableVariant[];
    variantId: number;
    quantity: number;
}

interface Quote {
    subtotal: Money;
    shipping_fee: Money;
    tax: Money;
    tax_inclusive?: boolean;
    total: Money;
    serviceable?: boolean;
    error_message?: string | null;
    cash_on_delivery?: { available: boolean; reason: string | null };
}

const MAX_PER_LINE = 25; // Order::MAX_QUANTITY_PER_LINE
const NEW_ADDRESS = "new";
const EMPTY_ADDRESS: TypedAddress = { full_name: "", phone: "", address: "", city: "", state: "", zip_code: "", country: "IN" };

const inputCls = "w-full rounded-lg border border-slate-200 bg-white px-3 py-2 text-sm text-slate-800 outline-none focus:border-slate-400 focus:ring-2 focus:ring-slate-100";

function Section({ icon, title, children }: { icon: React.ReactNode; title: string; children: React.ReactNode }) {
    return (
        <section className="space-y-3">
            <h3 className="flex items-center gap-2 text-[11px] font-bold uppercase tracking-widest text-slate-500">
                <span className="text-slate-400">{icon}</span>
                {title}
            </h3>
            {children}
        </section>
    );
}

/** A product's variants that can be sold now: active and in stock. */
function sellableVariants(product: Product): SellableVariant[] {
    return (product.variants ?? [])
        .filter((v) => (v as { is_active?: boolean }).is_active !== false && Number(v.stock) > 0 && v.id !== undefined)
        .map((v) => ({ id: Number(v.id), name: v.name, price: v.price, stock: Number(v.stock) }));
}

function lowestPrice(variants: SellableVariant[]): Money {
    return variants.reduce<Money>((min, v) => (toPaise(v.price) < toPaise(min) ? v.price : min), variants[0].price);
}

function addressReady(address: TypedAddress) {
    return Boolean(
        address.full_name.trim() && address.phone.trim() && address.address.trim() && address.city.trim() &&
        address.state && /^\d{6}$/.test(address.zip_code.trim()),
    );
}

interface Props {
    isOpen: boolean;
    onClose: () => void;
    onSave: (payload: StaffOrderPayload, customerName: string) => Promise<void> | void;
    isLoading?: boolean;
}

export default function AddOrderModal({ isOpen, onClose, onSave, isLoading }: Props) {
    const [customer, setCustomer] = useState<User | null>(null);
    const [customerQuery, setCustomerQuery] = useState("");
    const [addressChoice, setAddressChoice] = useState<string>(NEW_ADDRESS);
    const [typedAddress, setTypedAddress] = useState<TypedAddress>(EMPTY_ADDRESS);
    const [productQuery, setProductQuery] = useState("");
    const [lines, setLines] = useState<Line[]>([]);
    const [quote, setQuote] = useState<Quote | null>(null);
    const [quoteError, setQuoteError] = useState<string | null>(null);
    const [quoting, setQuoting] = useState(false);
    const [paymentMethod, setPaymentMethod] = useState<"online" | "cash_on_delivery">("online");

    useEffect(() => {
        if (!isOpen) return;
        setCustomer(null);
        setCustomerQuery("");
        setAddressChoice(NEW_ADDRESS);
        setTypedAddress(EMPTY_ADDRESS);
        setProductQuery("");
        setLines([]);
        setQuote(null);
        setQuoteError(null);
        setPaymentMethod("online");
    }, [isOpen]);

    /* ── Customer ── */
    const debouncedCustomerQuery = useDebouncedValue(customerQuery.trim());
    const customers = useQuery({
        queryKey: ["staff-order-customers", debouncedCustomerQuery],
        queryFn: async () => (await UserAPI.list({ role: "customer", q: debouncedCustomerQuery, per_page: 8 })).data?.data ?? [],
        enabled: isOpen && !customer && debouncedCustomerQuery.length >= 2,
    });

    const savedAddresses = useQuery({
        queryKey: ["staff-order-addresses", customer?.id],
        queryFn: async () => (await StaffOrderAPI.customerAddresses(customer!.id)).data ?? [],
        enabled: Boolean(customer),
    });
    // A newly chosen customer: start from their default address, or a blank form with their name.
    useEffect(() => {
        const list = savedAddresses.data ?? [];
        const preferred = list.find((a) => a.is_default) ?? list[0];
        setAddressChoice(preferred ? String(preferred.id) : NEW_ADDRESS);
        setTypedAddress({ ...EMPTY_ADDRESS, full_name: customer?.name ?? "", phone: customer?.phone_number ?? "" });
    }, [savedAddresses.data, customer]);

    const states = useQuery({
        queryKey: ["country-details", "IN"],
        queryFn: () => addressMetadataService.getCountryDetails("IN"),
        enabled: isOpen,
        staleTime: Infinity,
    });

    const savedAddress: CustomerAddress | undefined = (savedAddresses.data ?? []).find((a) => String(a.id) === addressChoice);
    const deliveryAddress: TypedAddress | null = savedAddress
        ? addressSnapshot(savedAddress)
        : addressReady(typedAddress) ? typedAddress : null;

    /* ── Products ── */
    const debouncedProductQuery = useDebouncedValue(productQuery.trim());
    const products = useQuery({
        queryKey: ["staff-order-products", debouncedProductQuery],
        queryFn: async () => {
            const res = await productService.getProducts({ search: debouncedProductQuery, per_page: 8 });
            const list: Product[] = res.data?.data ?? [];
            return list.filter((p) => p.status === "active" && sellableVariants(p).length > 0);
        },
        enabled: isOpen && debouncedProductQuery.length >= 2,
    });

    const addProduct = (product: Product) => {
        const variants = sellableVariants(product);
        setLines((current) => {
            if (current.some((l) => l.productId === Number(product.id) && l.variantId === variants[0].id)) return current;
            return [...current, { productId: Number(product.id), productName: product.name, variants, variantId: variants[0].id, quantity: 1 }];
        });
        setProductQuery("");
    };
    const updateLine = (index: number, change: Partial<Line>) =>
        setLines((current) => current.map((line, i) => (i === index ? { ...line, ...change } : line)));
    const removeLine = (index: number) => setLines((current) => current.filter((_, i) => i !== index));

    const items = useMemo(
        () => lines.map((l) => ({ product_id: l.productId, product_variant_id: l.variantId, quantity: l.quantity })),
        [lines],
    );

    /* ── Price, from the server (the quote checkout uses) ── */
    const quoteKey = useDebouncedValue(JSON.stringify({ items, address: deliveryAddress }), 400);
    useEffect(() => {
        const { items: quoteItems, address } = JSON.parse(quoteKey) as { items: StaffOrderPayload["items"]; address: TypedAddress | null };
        setQuote(null);
        setQuoteError(null);
        if (!customer || !address || quoteItems.length === 0) return;

        let current = true;
        setQuoting(true);
        orderService.previewOrder({ items: quoteItems, shipping_address: address })
            .then((res: { success?: boolean; data?: Quote; message?: string }) => {
                if (!current) return;
                if (res.success && res.data && res.data.serviceable !== false) {
                    setQuote(res.data);
                    if (!res.data.cash_on_delivery?.available) setPaymentMethod("online");
                }
                else setQuoteError(res.data?.error_message || res.message || "This order can't be priced.");
            })
            .catch((err: { message?: string }) => {
                if (current) setQuoteError(err?.message || "This order can't be priced.");
            })
            .finally(() => {
                if (current) setQuoting(false);
            });
        return () => {
            current = false;
        };
    }, [quoteKey, customer]);

    const canCreate = Boolean(customer && deliveryAddress && lines.length > 0 && quote && !quoting && !isLoading);

    const handleCreate = () => {
        if (!canCreate || !customer || !quote) return;
        onSave(
            {
                customer_id: customer.id,
                ...(savedAddress ? { address_id: savedAddress.id } : { shipping_address: typedAddress }),
                items,
                expected_total: String(quote.total),
                payment_method: paymentMethod,
            },
            customer.name,
        );
    };
    const cashOnDelivery = paymentMethod === "cash_on_delivery";

    const footer = (
        <div className="flex w-full flex-wrap items-center justify-between gap-3">
            <p className="text-xs text-slate-500">
                {cashOnDelivery
                    ? "The order is confirmed now and the customer is emailed. The courier collects the total."
                    : "The customer is emailed a link to pay online. Items are held for 3 days."}
            </p>
            <div className="flex gap-2">
                <Button variant="outline" onClick={onClose} disabled={isLoading}>Cancel</Button>
                <Button onClick={handleCreate} disabled={!canCreate} isLoading={isLoading}>
                    {cashOnDelivery
                        ? `Create cash-on-delivery order${quote ? ` (${formatMoney(quote.total)})` : ""}`
                        : quote ? `Create order and email link (${formatMoney(quote.total)})` : "Create order and email link"}
                </Button>
            </div>
        </div>
    );

    return (
        <Modal isOpen={isOpen} onClose={onClose} title="Create an order for a customer" size="lg" footer={footer}>
            <div className="space-y-7">
                <p className="text-sm text-slate-600">
                    For orders taken by phone or message. Prices, shipping and GST come from the catalogue and store settings.
                </p>

                {/* Customer */}
                <Section icon={<UserIcon className="h-3.5 w-3.5" />} title="Customer">
                    {customer ? (
                        <div className="flex items-center justify-between rounded-xl border border-slate-200 bg-slate-50 px-4 py-3">
                            <div className="text-sm">
                                <p className="font-semibold text-slate-900">{customer.name}</p>
                                <p className="text-slate-500">{[customer.email_address, customer.phone_number].filter(Boolean).join(" · ")}</p>
                            </div>
                            <button type="button" onClick={() => setCustomer(null)} className="text-xs font-semibold text-slate-600 hover:text-slate-900">
                                Change
                            </button>
                        </div>
                    ) : (
                        <div className="space-y-2">
                            <div className="relative">
                                <Search className="pointer-events-none absolute left-3 top-2.5 h-4 w-4 text-slate-400" />
                                <input
                                    className={`${inputCls} pl-9`}
                                    placeholder="Search customers by name, email or phone"
                                    value={customerQuery}
                                    onChange={(e) => setCustomerQuery(e.target.value)}
                                    aria-label="Search customers"
                                />
                            </div>
                            {customers.data && customers.data.length === 0 && (
                                <p className="text-xs text-slate-500">No customer matches. The customer needs an account on the store first.</p>
                            )}
                            {customers.data && customers.data.length > 0 && (
                                <ul className="divide-y divide-slate-100 rounded-xl border border-slate-200">
                                    {customers.data.map((c) => (
                                        <li key={c.id}>
                                            <button type="button" onClick={() => setCustomer(c)} className="w-full px-4 py-2.5 text-left text-sm hover:bg-slate-50">
                                                <span className="font-medium text-slate-900">{c.name}</span>
                                                <span className="text-slate-500"> · {c.email_address}{c.phone_number ? ` · ${c.phone_number}` : ""}</span>
                                            </button>
                                        </li>
                                    ))}
                                </ul>
                            )}
                        </div>
                    )}
                </Section>

                {/* Delivery address */}
                {customer && (
                    <Section icon={<MapPin className="h-3.5 w-3.5" />} title="Deliver to">
                        <div className="space-y-2">
                            {(savedAddresses.data ?? []).map((a) => (
                                <label key={a.id} className="flex cursor-pointer items-start gap-3 rounded-xl border border-slate-200 px-4 py-3 text-sm has-[:checked]:border-slate-900">
                                    <input type="radio" name="address" className="mt-1" checked={addressChoice === String(a.id)} onChange={() => setAddressChoice(String(a.id))} />
                                    <span>
                                        <span className="font-medium text-slate-900">{a.full_name}</span>
                                        <span className="block text-slate-600">
                                            {[a.address_line_1, a.address_line_2, a.city, a.state, a.postal_code].filter(Boolean).join(", ")}
                                        </span>
                                    </span>
                                </label>
                            ))}
                            <label className="flex cursor-pointer items-center gap-3 rounded-xl border border-slate-200 px-4 py-3 text-sm has-[:checked]:border-slate-900">
                                <input type="radio" name="address" checked={addressChoice === NEW_ADDRESS} onChange={() => setAddressChoice(NEW_ADDRESS)} />
                                <span className="font-medium text-slate-900">{(savedAddresses.data ?? []).length ? "Another address" : "Enter the delivery address"}</span>
                            </label>
                        </div>
                        {addressChoice === NEW_ADDRESS && (
                            <div className="grid grid-cols-1 gap-3 sm:grid-cols-2">
                                <input className={inputCls} placeholder="Full name" aria-label="Full name" value={typedAddress.full_name} onChange={(e) => setTypedAddress({ ...typedAddress, full_name: e.target.value })} />
                                <input className={inputCls} placeholder="Mobile number" aria-label="Mobile number" inputMode="tel" value={typedAddress.phone} onChange={(e) => setTypedAddress({ ...typedAddress, phone: e.target.value })} />
                                <input className={`${inputCls} sm:col-span-2`} placeholder="House, street, area" aria-label="Street address" value={typedAddress.address} onChange={(e) => setTypedAddress({ ...typedAddress, address: e.target.value })} />
                                <input className={inputCls} placeholder="City" aria-label="City" value={typedAddress.city} onChange={(e) => setTypedAddress({ ...typedAddress, city: e.target.value })} />
                                <select className={inputCls} aria-label="State" value={typedAddress.state} onChange={(e) => setTypedAddress({ ...typedAddress, state: e.target.value })}>
                                    <option value="">State / Union Territory</option>
                                    {(states.data?.subdivisions ?? []).map((s) => <option key={s.code} value={s.name}>{s.name}</option>)}
                                </select>
                                <input className={inputCls} placeholder="PIN code" aria-label="PIN code" inputMode="numeric" maxLength={6} value={typedAddress.zip_code} onChange={(e) => setTypedAddress({ ...typedAddress, zip_code: e.target.value.replace(/\D/g, "") })} />
                            </div>
                        )}
                    </Section>
                )}

                {/* Items */}
                {customer && (
                    <Section icon={<Package className="h-3.5 w-3.5" />} title="Items">
                        <div className="relative">
                            <Search className="pointer-events-none absolute left-3 top-2.5 h-4 w-4 text-slate-400" />
                            <input className={`${inputCls} pl-9`} placeholder="Search products to add" aria-label="Search products" value={productQuery} onChange={(e) => setProductQuery(e.target.value)} />
                        </div>
                        {productQuery.trim().length >= 2 && products.data && (
                            <ul className="divide-y divide-slate-100 rounded-xl border border-slate-200">
                                {products.data.length === 0 && <li className="px-4 py-2.5 text-xs text-slate-500">No product in stock matches.</li>}
                                {products.data.map((p) => (
                                    <li key={p.id}>
                                        <button type="button" onClick={() => addProduct(p)} className="w-full px-4 py-2.5 text-left text-sm hover:bg-slate-50">
                                            <span className="font-medium text-slate-900">{p.name}</span>
                                            <span className="text-slate-500"> · from {formatMoney(lowestPrice(sellableVariants(p)))}</span>
                                        </button>
                                    </li>
                                ))}
                            </ul>
                        )}

                        {lines.length > 0 && (
                            <ul className="divide-y divide-slate-100 rounded-xl border border-slate-200">
                                {lines.map((line, index) => {
                                    const variant = line.variants.find((v) => v.id === line.variantId) ?? line.variants[0];
                                    const maxQty = Math.min(variant.stock, MAX_PER_LINE);
                                    return (
                                        <li key={`${line.productId}-${index}`} className="flex flex-wrap items-center gap-3 px-4 py-3 text-sm">
                                            <span className="min-w-[8rem] flex-1 font-medium text-slate-900">{line.productName}</span>
                                            {line.variants.length > 1 && (
                                                <select className={`${inputCls} w-auto`} aria-label="Variant" value={line.variantId} onChange={(e) => updateLine(index, { variantId: Number(e.target.value), quantity: 1 })}>
                                                    {line.variants.map((v) => <option key={v.id} value={v.id}>{v.name}</option>)}
                                                </select>
                                            )}
                                            <QuantityInput
                                                className={`${inputCls} w-20`}
                                                quantity={line.quantity}
                                                max={maxQty}
                                                onChange={(quantity) => updateLine(index, { quantity })}
                                            />
                                            <span className="w-24 text-right text-slate-600">{formatMoney(variant.price)} each</span>
                                            <button type="button" onClick={() => removeLine(index)} aria-label={`Remove ${line.productName}`} className="text-slate-400 hover:text-rose-500">
                                                <Trash2 className="h-4 w-4" />
                                            </button>
                                        </li>
                                    );
                                })}
                            </ul>
                        )}
                    </Section>
                )}

                {/* Price */}
                {customer && lines.length > 0 && (
                    <div className="rounded-xl border border-slate-200 bg-slate-50 px-4 py-3 text-sm">
                        {!deliveryAddress ? (
                            <p className="text-slate-500">Enter the delivery address to see the price.</p>
                        ) : quoteError ? (
                            <p className="flex items-center gap-2 text-rose-600"><AlertCircle className="h-4 w-4" />{quoteError}</p>
                        ) : !quote ? (
                            <p className="text-slate-500">Pricing…</p>
                        ) : (
                            <dl className="space-y-1">
                                <div className="flex justify-between"><dt className="text-slate-600">Subtotal</dt><dd>{formatMoney(quote.subtotal, { showPaise: true })}</dd></div>
                                <div className="flex justify-between"><dt className="text-slate-600">Shipping</dt><dd>{formatMoney(quote.shipping_fee, { showPaise: true })}</dd></div>
                                {!quote.tax_inclusive && (
                                    <div className="flex justify-between"><dt className="text-slate-600">GST</dt><dd>{formatMoney(quote.tax, { showPaise: true })}</dd></div>
                                )}
                                <div className="flex justify-between border-t border-slate-200 pt-1 font-semibold text-slate-900"><dt>Customer pays</dt><dd>{formatMoney(quote.total, { showPaise: true })}</dd></div>
                                {quote.tax_inclusive && toPaise(quote.tax) > 0 && <p className="text-right text-xs text-slate-500">{includedGstNote(quote.tax)}</p>}
                            </dl>
                        )}
                    </div>
                )}

                {/* Payment */}
                {quote && (
                    <fieldset className="space-y-2">
                        <legend className="text-[11px] font-bold uppercase tracking-widest text-slate-500">Payment</legend>
                        <label className="flex items-center gap-2 text-sm text-slate-700">
                            <input type="radio" name="staff_payment_method" checked={!cashOnDelivery} onChange={() => setPaymentMethod("online")} />
                            Email the customer a link to pay online
                        </label>
                        <label className={`flex items-center gap-2 text-sm ${quote.cash_on_delivery?.available ? "text-slate-700" : "text-slate-400"}`}>
                            <input
                                type="radio"
                                name="staff_payment_method"
                                checked={cashOnDelivery}
                                disabled={!quote.cash_on_delivery?.available}
                                onChange={() => setPaymentMethod("cash_on_delivery")}
                            />
                            Cash on delivery
                            {!quote.cash_on_delivery?.available && quote.cash_on_delivery?.reason && (
                                <span className="text-xs">({quote.cash_on_delivery.reason})</span>
                            )}
                        </label>
                    </fieldset>
                )}
            </div>
        </Modal>
    );
}
