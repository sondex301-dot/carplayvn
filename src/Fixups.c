// Runs before any Objective-C code in this image to sign constant CFString and global block
// isa pointers on arm64e when cross-compiled with Linux clang.
#include <dlfcn.h>
#include <stdint.h>
#include <string.h>
#include <mach/mach.h>
#include <mach-o/dyld.h>
#include <mach-o/getsect.h>
#include <mach-o/loader.h>
#include <sys/mman.h>
#include <unistd.h>

#if __has_feature(ptrauth_calls)
#include <ptrauth.h>

#define ISA_DISCRIMINATOR 0x6AE1

extern void *_NSConcreteGlobalBlock[32];
extern void *__CFConstantStringClassReference[];

static int cpvn_set_writable(void *start, size_t size, int writable)
{
    uintptr_t pageSize = (uintptr_t)getpagesize();
    uintptr_t page = (uintptr_t)start & ~(pageSize - 1);
    size_t length = ((uintptr_t)start + size) - page;
    int prot = writable ? (PROT_READ | PROT_WRITE) : PROT_READ;
    if (mprotect((void *)page, length, prot) == 0)
    {
        return 1;
    }
    return vm_protect(mach_task_self(), (vm_address_t)page, length, 0,
                      writable ? (VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY) : VM_PROT_READ) == KERN_SUCCESS;
}

static void *cpvn_sign_isa(void *value, void **slot)
{
    void *raw = ptrauth_strip(value, ptrauth_key_asda);
    return ptrauth_sign_unauthenticated(raw, ptrauth_key_asda, ptrauth_blend_discriminator(slot, ISA_DISCRIMINATOR));
}

static void cpvn_fix_cfstrings(const struct mach_header_64 *header, const char *segment)
{
    unsigned long size = 0;
    uint8_t *data = getsectiondata(header, segment, "__cfstring", &size);
    if (!data || size < 32)
    {
        return;
    }
    void *cls = ptrauth_strip((void *)__CFConstantStringClassReference, ptrauth_key_asda);
    int isConst = strcmp(segment, "__DATA") != 0;
    if (isConst && !cpvn_set_writable(data, size, 1))
    {
        return;
    }
    for (unsigned long offset = 0; offset + 32 <= size; offset += 32)
    {
        void **slot = (void **)(data + offset);
        if (ptrauth_strip(*slot, ptrauth_key_asda) == cls)
        {
            *slot = cpvn_sign_isa(*slot, slot);
        }
    }
    if (isConst)
    {
        cpvn_set_writable(data, size, 0);
    }
}

static void cpvn_fix_global_blocks(const struct mach_header_64 *header, const char *segment)
{
    unsigned long size = 0;
    uint8_t *data = getsectiondata(header, segment, "__const", &size);
    if (!data || size < 32)
    {
        return;
    }
    void *cls = ptrauth_strip((void *)_NSConcreteGlobalBlock, ptrauth_key_asda);
    int isConst = strcmp(segment, "__DATA") != 0;
    int opened = 0;
    for (unsigned long offset = 0; offset + 32 <= size; offset += sizeof(void *))
    {
        void **slot = (void **)(data + offset);
        if (ptrauth_strip(*slot, ptrauth_key_asda) == cls)
        {
            if (isConst && !opened)
            {
                if (!cpvn_set_writable(data, size, 1))
                {
                    return;
                }
                opened = 1;
            }
            *slot = cpvn_sign_isa(*slot, slot);
        }
    }
    if (opened)
    {
        cpvn_set_writable(data, size, 0);
    }
}

__attribute__((constructor(101))) static void cpvn_fixup_isa_pointers(void)
{
    Dl_info info;
    if (!dladdr((const void *)&cpvn_fixup_isa_pointers, &info) || !info.dli_fbase)
    {
        return;
    }
    const struct mach_header_64 *header = (const struct mach_header_64 *)info.dli_fbase;
    cpvn_fix_cfstrings(header, "__DATA_CONST");
    cpvn_fix_cfstrings(header, "__DATA");
    cpvn_fix_global_blocks(header, "__DATA_CONST");
    cpvn_fix_global_blocks(header, "__DATA");
}
#endif
