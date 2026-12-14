import { Link } from 'react-router';
import { Package, Mail, Phone, MapPin, Facebook, Twitter, Instagram, Linkedin } from 'lucide-react';
import { ROUTES } from '../config/routes.constants';
import { FOOTER, CONTACT, BRAND } from '../config/ui.config';
import { useStorefront } from '../contexts/useStorefront';

export default function Footer() {
  const { config: storefront } = useStorefront();
  const currentYear = new Date().getFullYear();

  const brandName = storefront?.store_name || BRAND.name;
  // Only what the store has set: no stock description, no placeholder social accounts.
  const description = storefront?.description;
  const contact = storefront?.contact || CONTACT;
  const social = storefront?.social_links ?? {};
  const copyrightText = storefront?.footer?.copyright_text || `© ${currentYear} ${brandName}. All rights reserved.`;

  return (
    <footer className="bg-neutral-900 text-neutral-300">
      <div className="max-w-7xl mx-auto px-4 sm:px-6 lg:px-8 py-12">
        <div className="grid grid-cols-1 md:grid-cols-2 lg:grid-cols-4 gap-8">
          {/* Brand */}
          <div>
            <Link to={ROUTES.HOME} className="flex items-center gap-2 mb-4">
              <div className="w-10 h-10 bg-linear-to-br from-primary-600 to-accent-600 rounded-lg flex items-center justify-center">
                <Package className="w-6 h-6 text-white" />
              </div>
              <span className="text-2xl font-bold text-white">{brandName}</span>
            </Link>
            {description && (
              <p className="text-sm text-neutral-400 mb-4">
                {description}
              </p>
            )}

            {/* Social Media */}
            <div className="flex gap-3">
              {social.facebook && (
                <a href={social.facebook} aria-label="Facebook" className="p-2 bg-neutral-800 hover:bg-primary-600 rounded-lg transition-colors" target="_blank" rel="noreferrer">
                  <Facebook className="w-5 h-5" />
                </a>
              )}
              {social.twitter && (
                <a href={social.twitter} aria-label="Twitter" className="p-2 bg-neutral-800 hover:bg-primary-600 rounded-lg transition-colors" target="_blank" rel="noreferrer">
                  <Twitter className="w-5 h-5" />
                </a>
              )}
              {social.instagram && (
                <a href={social.instagram} aria-label="Instagram" className="p-2 bg-neutral-800 hover:bg-primary-600 rounded-lg transition-colors" target="_blank" rel="noreferrer">
                  <Instagram className="w-5 h-5" />
                </a>
              )}
              {social.linkedin && (
                <a href={social.linkedin} aria-label="LinkedIn" className="p-2 bg-neutral-800 hover:bg-primary-600 rounded-lg transition-colors" target="_blank" rel="noreferrer">
                  <Linkedin className="w-5 h-5" />
                </a>
              )}
            </div>
          </div>

          {/* Quick Links */}
          <div>
            <h3 className="text-white text-lg font-semibold mb-4">{FOOTER.sections.quickLinks.title}</h3>
            <ul className="space-y-2 text-sm">
              <li>
                <Link to={ROUTES.HOME} className="hover:text-primary-400 transition-colors">
                  {FOOTER.sections.quickLinks.home}
                </Link>
              </li>
              <li>
                <Link to={ROUTES.PRODUCTS} className="hover:text-primary-400 transition-colors">
                  {FOOTER.sections.quickLinks.products}
                </Link>
              </li>
              <li>
                <Link to={ROUTES.CART} className="hover:text-primary-400 transition-colors">
                  {FOOTER.sections.quickLinks.cart}
                </Link>
              </li>
              {storefront?.pages?.about && (
                <li>
                  <Link to={ROUTES.ABOUT} className="hover:text-primary-400 transition-colors">
                    About us
                  </Link>
                </li>
              )}
            </ul>
          </div>

          {/* Customer Service */}
          <div>
            <h3 className="text-white text-lg font-semibold mb-4">{FOOTER.sections.customerService.title}</h3>
            <ul className="space-y-2 text-sm">
              <li>
                <Link to={ROUTES.CONTACT_US} className="hover:text-primary-400 transition-colors">
                  {FOOTER.sections.customerService.contact}
                </Link>
              </li>
              <li>
                <Link to={ROUTES.TRACK_ORDER} className="hover:text-primary-400 transition-colors">
                  Track your order
                </Link>
              </li>
              {storefront?.pages?.faq && (
                <li>
                  <Link to={ROUTES.FAQ} className="hover:text-primary-400 transition-colors">
                    FAQ
                  </Link>
                </li>
              )}
              <li>
                <Link to={ROUTES.SHIPPING_POLICY} className="hover:text-primary-400 transition-colors">
                  {FOOTER.sections.customerService.shipping}
                </Link>
              </li>
              <li>
                <Link to={ROUTES.REFUND_POLICY} className="hover:text-primary-400 transition-colors">
                  {FOOTER.sections.customerService.returns}
                </Link>
              </li>
              <li>
                <Link to={ROUTES.CONTACT_US} className="hover:text-primary-400 transition-colors">
                  Grievance Redressal
                </Link>
              </li>
            </ul>
          </div>

          {/* Contact Info */}
          <div>
            <h3 className="text-white text-lg font-semibold mb-4">{FOOTER.sections.contactUs.title}</h3>
            <ul className="space-y-3 text-sm">
              {contact.email && (
                <li className="flex items-start gap-2">
                  <Mail className="w-5 h-5 text-primary-400 shrink-0 mt-0.5" />
                  <a href={`mailto:${contact.email}`} className="hover:text-primary-400 transition-colors">{contact.email}</a>
                </li>
              )}
              {contact.phone && (
                <li className="flex items-start gap-2">
                  <Phone className="w-5 h-5 text-primary-400 shrink-0 mt-0.5" />
                  <span>{contact.phone}</span>
                </li>
              )}
              {contact.address && (
                <li className="flex items-start gap-2">
                  <MapPin className="w-5 h-5 text-primary-400 shrink-0 mt-0.5" />
                  <span>{contact.address}</span>
                </li>
              )}
            </ul>
          </div>
        </div>

        {/* Bottom Bar */}
        <div className="border-t border-neutral-800 mt-8 pt-8">
          <div className="flex flex-col md:flex-row justify-between items-center gap-4 text-sm text-neutral-400">
            <p>{copyrightText}</p>
            <div className="flex gap-6">
              <Link to={ROUTES.PRIVACY} className="hover:text-primary-400 transition-colors">
                {FOOTER.legal.privacyPolicy}
              </Link>
              <Link to={ROUTES.TERMS} className="hover:text-primary-400 transition-colors">
                {FOOTER.legal.termsOfService}
              </Link>
              <Link to={ROUTES.REFUND_POLICY} className="hover:text-primary-400 transition-colors">
                Refund Policy
              </Link>
            </div>
          </div>
        </div>
      </div>
    </footer>
  );
}

