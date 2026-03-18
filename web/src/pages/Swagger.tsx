import { useEffect } from 'react';

export default function Swagger() {
  useEffect(() => {
    window.location.href = '/swagger';
  }, []);

  return null;
}
