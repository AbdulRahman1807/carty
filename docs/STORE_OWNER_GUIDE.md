# Store owner guide

How to run your store day to day. Your store's admin is at `/admin` on your store's address. Sign in with the owner account you were given.

## Who can do what

There are two kinds of admin account.

| Task | Owner | Staff |
|---|---|---|
| Orders, shipping, returns | Yes | Yes |
| Products, categories, product fields, collections, online store (including the About and FAQ pages) | Yes | Yes |
| Reviews: publish, reject, reply | Yes | Yes |
| Customers | Yes | Yes |
| Settings, team, activity log | Yes | No |
| Publish or unpublish the store, launch checklist | Yes | No |
| Payment reviews, refunds that need checking | Yes | No |
| Coupons | Yes | No |

Invite people under **Settings → Team** as Staff or Owner. They get an email invitation, which expires if not accepted.

## Before you go live

Open **Settings → Store status**. The **Launch checklist** shows what is still missing:

- Legal details: registered business name, address and grievance officer
- GST registration: your GSTIN or GST state, or mark the store as GST-exempt
- Customer support email
- Order notification emails
- Payments connected (Razorpay, live mode)
- Payment webhooks set up, and at least one webhook received
- At least one active product with stock
- Your own email address verified

The store cannot be published until the legal details are filled in and your email is verified. When the list is complete, click **Publish store** on the same tab. **Return to draft** takes it offline again.

## Daily orders

Open **Orders**. Each order moves through these steps:

1. **Mark processing**: you are packing it.
2. **Mark shipped**: choose the courier (or **Other courier** and type its name) and enter the tracking number. The customer gets an email with the tracking details.
3. **Mark delivered**: once the courier confirms delivery.

If the courier could not deliver and is bringing the parcel back (RTO), use **Mark returned** on the shipped order. You can put the items back into stock.

**Cancel** stops an order that has not shipped. Shoppers can also cancel their own order until it ships, from their account, or from the order's page if they checked out as a guest. A paid order is refunded automatically.

Customers who checked out without an account can find their order under **Track your order** (in the store's footer) with the order number and the email or phone they used. Their order emails link there.

To take an order over the phone or on WhatsApp, use **Create order**. You can email the customer a link to pay online, or take it as cash on delivery.

### Tax invoices

Each order gets a GST tax invoice when it is paid online, or when you mark a cash order shipped. The invoice PDF is attached to that email to the customer. Customers can also download it from their order page, and you can download it from the order's **GST & Invoice** section. It shows your legal name, registered address and GSTIN as they were when the invoice was issued, so fill those in under **Settings → Legal & tax** before you go live.

A refund, or a cash order the courier brings back, gets a GST credit note against the invoice. The refund email carries it, and it can be downloaded from the same places as the invoice.

## Cash on delivery

Turn it on or off under **Settings → Payments**. **Largest cash-on-delivery order (₹)** sets the highest order total that can be paid in cash.

- The GST invoice for a cash order is issued when you mark it shipped.
- When a cash order arrives, click **Delivered, cash collected** to confirm you have the money.

## Returns and refunds

Customers request a return from their account's order history. Guests request one from their order's page, which they open through **Track your order**. In the order you can **Approve** or **Decline** the request. When the items come back, click **Items received**, check the refund amount and confirm.

- Orders paid online are refunded through Razorpay.
- Cash orders are refunded by you directly. Record how you paid (UPI, bank transfer or cash) and the reference, so the customer's email and the credit note are correct.

## Needs attention

Owners only. **Needs attention** in the sidebar lists money problems for you to check. You are also emailed about each one.

- **Payments to review**: for example a payment that arrived after the order expired, a duplicate payment, or an amount that doesn't match. Open the order under **Orders** to act on it.
- **Refund records that don't match Razorpay**: check the refund in Razorpay, then click **Mark resolved**, choose **Fixed** or **No action needed**, and write a note.

## Products

Open **Products** → **Add Product**. Each product can have variants (for example size or colour), each with its own price and stock, and several images. Products with no stock show as out of stock and cannot be bought. The Products page shows counts of low-stock and out-of-stock items.

### MRP and discounts

Each variant has an optional **MRP**. Enter the maximum retail price printed on the pack or label, not a made-up "original" price. When the MRP is above the price, shoppers see it struck through with the discount, for example M.R.P.: ~~₹799~~ 37% off. The percentage is worked out for you and rounded down. The price can't be set higher than the MRP. Leave the MRP empty to show the price alone.

The MRP includes all taxes, so it is only shown while **Product prices include GST** (Settings → Legal & tax) is ticked.

### Specifications, sizes and colours

- **Specifications** tab: facts shown as a table on the product page, for example `Material: Cotton`. Up to 30 per product.
- **Variants** tab → **Add option**: for a product that comes in sizes or colours, name the option (for example `Colour`) and add each value once (`Black`, `Navy`), pressing Enter after each. Add a second option (`Size`: `M`, `L`) and a variant is made for every combination, each with its own price, stock and SKU. Shoppers pick a colour, then a size. A product with no options has a single price and stock.
- To correct a value, edit it where it is listed: its variants are renamed and keep their stock and SKUs. Removing a value removes its variants. If you don't sell one combination, remove just that variant; it is listed under **Not sold**, where you can add it back. A variant that has been ordered can't be removed: set its stock to 0.
- A size or colour with no stock can still be picked. It is crossed out, **Add to Cart** stays off, and a signed-in shopper can ask to be emailed when it is back (see below).
- To hide a size from shoppers without deleting it, set **Variant active** to `FALSE` in the spreadsheet (see below) and import. Shoppers no longer see it; you still do, and you can switch it back on the same way.

### Product fields

**Product fields** (owners and staff) is where you say what your products can have, for example size, blade steel or warranty. A field is text, a number with an optional unit, or a pick list. Offer it on all products or on chosen categories; subcategories get it too. The category editor shows a category's fields and lets you set their order.

You fill the values in on each product's **Specifications** tab, which asks for the fields of the product's category first and lists anything else under **Other specs**. If you change a product's category, values for fields the new one doesn't offer are kept under **Not used by this category** until you remove them. On the product page, field values come first, in order, and numbers show their unit (type the number without it).

Already typed something as a specification on many products? Under **Other specs in use**, **Make this a field** turns those into a field's values (or **Add to field**, when the field exists). **Preview** shows what would change and which values stay as they are.

A pick list can also be a shop filter: tick **Let shoppers filter by it**, and the filter panel on the product pages lists its choices, with a count for each. Only values filled in on the field count: something typed under **Other specs** isn't filtered until you turn it into a field.

Renaming a field renames its values and the collection rules that use it. Changing a field's kind, or removing a choice, is refused while a product has a value that wouldn't fit. Deleting a field keeps its values, as ordinary specifications.

### Back-in-stock emails

On a sold-out size, signed-in shoppers see **Email me when it's back**. A few minutes after the size is in stock again (a restock, a cancelled order, a size switched back on or an import all count), each of them gets one email, and the request is closed. Guests can't sign up for this. Nothing to set up. Requests made while the store is a draft are held until it is published.

Group products into **Categories** for the shop menu, and into **Collections** for curated lists (for example "New arrivals" or "Under ₹999").

A category can only be deleted once it is empty: move or delete its products and subcategories, and delete or change any coupon limited to it, first. Deleting a category never deletes products.

### Many products at once (spreadsheet)

On **Products**, **Export** downloads every product as a CSV file, one row per variant. Edit it in Excel or Google Sheets, save it as **CSV UTF-8**, then use **Import** → **Check file** → **Import**.

- **Handle** is the product's web address (for example `linen-shirt`). A handle your store already has updates that product; a new one adds a product.
- Variants are matched by **Variant SKU**. A new SKU adds a variant. Products and variants not in the file are left as they are.
- **Variant MRP** is optional. An empty cell removes the MRP; leaving the column out of the file keeps it.
- **Variant stock** is read for new variants. For variants you already have, it is ignored unless you tick **Update stock from file** in the import window. Tick it only if you counted stock for this file: an export holds the stock at the time you made it, so importing it brings back units sold since.
- **Variant active**: `TRUE` or `FALSE`. `FALSE` hides that size from shoppers. An empty cell keeps what the variant has now.
- **Specifications**: one `Name: Value` per line in the cell. They replace the product's current list; an empty cell clears it. A name that is one of your product fields fills in that field, so the value has to suit it (one of its choices, or a number without the unit).
- **Status**, **GST rate (%)** and **HSN code** are in the file too. An empty Status keeps the current one.
- A category written as `Clothing > Shirts` is created if you don't have it yet.
- **Check file** lists every problem by row and saves nothing. **Import** saves the whole file, or nothing if any row has a problem.
- Images aren't imported. Add them in the product form.
- Up to 5,000 rows and 5 MB per file.

## Reviews

Only customers who have **received** a product (the order shows as delivered) can review it, once each. Customers write a review from the product page, or from the **Write a review** link on a delivered order. Store team accounts can't review.

**Review requests.** A week after an order is delivered, the customer gets one email asking them to review what they bought. The link opens a page that needs no sign-in, so customers who checked out as guests can review too. Every customer is asked, whatever the order was worth, and the email offers nothing in return. Orders being returned, and customers whose accounts were closed, are skipped. There are no reminders.

Switch this off under **Settings → Store details → Ask customers to review their order**. When it's first on, or switched back on, every order delivered in the last 30 days that is at least a week old gets its email within a few hours, so a store with many recent orders sends a batch at once.

A new review waits for you. A count appears next to **Reviews** in the sidebar. Open it, read each review, and choose **Publish** or **Reject**. Aim to decide within a few days. India's voluntary standard for online reviews (IS 19000:2022) says reviews that follow the rules should be published promptly, in any case within a month.

- **Reject only for breaking the rules:** spam or fake, abusive or offensive, not about the product, personal information (phone numbers, addresses), or the customer asked you to take it down (guests can't delete their own review once their emailed link has expired). You pick the reason, and the customer sees it. **Never reject a review for being negative.** Treat every review by the same rules, whatever it says about your product.
- **You can't edit a review.** If it shows a phone number, reject it with that reason; the customer can edit it and send it back.
- **Customers can edit or delete their own review.** An edit is checked again, and the published review says "Edited". Deleting is the customer's choice, and removes it for good.
- **The star rating is worked out from published reviews only.** You can't change it.
- Each decision is in the **Activity log** under Store content, with who made it.

### Reported reviews

A signed-in shopper can report someone else's published review from the product page, once, giving a reason (spam or fake, abusive, not about the product, personal information, or something else). Reporting never hides a review. Reported reviews show in the **Reported** tab, with the reasons.

- **Keep published** closes the reports and leaves the review up.
- **Reject** removes it, with a reason like any other rejection, and closes the reports.

### Replying to a review

On a published review, click **Reply** to answer in public (up to 1,000 characters). The reply shows under the review, and you can edit or remove it. You can reply to negative reviews too; stay polite and about the product.

### Removed reviews

A rejected review is kept for 180 days, so the customer can see why and edit it, and is then deleted for good. This runs by itself every night.

### Sorting and filtering

Shoppers can sort a product's reviews by newest, highest or lowest rating and show only 4 stars and up. Product listings have a **Top rated** sort and a "4 stars and up" filter. Nothing to set up.

The product page has a "How reviews work" note that tells customers these rules.

## Coupons

Open **Coupons** → **New coupon** (owners only). A code gives a percentage off (optionally capped at an amount) or a fixed amount off. You can also set:

- a minimum order value
- one category it applies to (including its subcategories); the minimum then counts only that category's items
- start and end times
- a limit on total uses, and uses per customer

Shoppers enter the code at checkout once their delivery address is filled in, and must be signed in to use it. A cancelled order gives its use back. A code that has been used can't be deleted; untick **Switched on** to stop it.

## Your storefront

**Online store** controls what customers see on the homepage:

- Banners, with optional phone images and a button link
- Announcements (the strip at the top of every page), with optional start and end dates
- Homepage sections (for example a row of products from a collection). Click **Save homepage** after changes.
- **About and FAQ**: your About page (plain text, up to 10,000 characters) and up to 30 questions with answers, which can be reordered. Click **Save**. A page with nothing in it isn't published and isn't linked from the footer; once it has text, the footer links to it and it appears in the sitemap for search engines. Only plain text is kept.

## What shoppers can do

Useful when someone calls with a question:

- **Wishlist**: signed-in shoppers save products with the heart; the list follows them to any device.
- **Move to wishlist**: in the cart, a line can be moved to the wishlist instead of removed.
- **Buy again**: on a delivered order in their account, one click puts the items that are still on sale back in the cart. Items no longer sold or out of stock are left out, and the shopper is told.
- **Check delivery**: the product page estimates delivery for a PIN code (see Settings below).
- **Search**: suggestions appear as the shopper types, and typos are forgiven.
- **Recently viewed** and **related products** on the product page.
- **Delete account**: from their account page, confirmed with their password. Their name, email, phone number, saved addresses, wishlist and reviews are removed. Their orders are kept for your tax records, without their personal details.

## Settings

| Tab | What it holds |
|---|---|
| Store details | Store name, tagline, description, logo, shopper wording (return reasons, review question, chat box hint), contact details, order notification emails |
| Legal & tax | Business name, registered address, grievance officer, GST details |
| Shipping & returns | Flat shipping rate, free shipping above an amount, return window in days, delivery times, PIN codes you can't deliver to |
| Payments | Razorpay connection, webhook, cash on delivery |
| Team | Invite, change and remove owners and staff |
| Activity | Who changed what, and when |
| Store status | Launch checklist, publish and return to draft |

### Remote areas

Orders to Andaman and Nicobar Islands, Ladakh and Lakshadweep pay ₹100 on top of the flat shipping rate, unless they qualify for free shipping.

### PIN codes you can't deliver to

Under **Settings → Shipping & returns**, **PIN codes we can't deliver to** lists the places you don't serve. You deliver everywhere in India except these. Enter a full 6-digit PIN, or the first 3 to 5 digits to rule out an area (`7440` covers 744000 to 744099). Shoppers who check one of these PINs on a product page are told you can't deliver there, and can't check out to it.

The **Standard** and **Remote-area delivery time** boxes set the "usually delivered in…" text on product pages. Write what your courier really does, for example `2-4 business days`.

## Getting help

Contact the person who set up your store. Have the order number ready if the question is about an order.
