import { ReactNode } from 'react';
import { Link, type LinkProps } from 'react-router';
import { buttonClasses, type ButtonSize, type ButtonVariant } from './buttonStyles';

interface ButtonLinkProps extends LinkProps {
  variant?: ButtonVariant;
  size?: ButtonSize;
  fullWidth?: boolean;
  leftIcon?: ReactNode;
  rightIcon?: ReactNode;
}

/** A link that looks like a button: one control, not a button inside a link. */
export default function ButtonLink({ variant, size, fullWidth, className, leftIcon, rightIcon, children, ...props }: ButtonLinkProps) {
  return (
    <Link className={buttonClasses({ variant, size, fullWidth, className })} {...props}>
      {leftIcon && <span className="inline-flex shrink-0" aria-hidden="true">{leftIcon}</span>}
      {children}
      {rightIcon && <span className="inline-flex shrink-0" aria-hidden="true">{rightIcon}</span>}
    </Link>
  );
}
