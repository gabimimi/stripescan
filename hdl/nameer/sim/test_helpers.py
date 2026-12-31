def signed16(v):
    """Read a 16-bit field from out_data as two's complement (bit 15 = sign)"""
    return v - 0x10000 if v & 0x8000 else v