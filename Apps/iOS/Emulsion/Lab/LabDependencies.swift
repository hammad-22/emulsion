// Until the lab screens import it, the Lab configurations compile against the EmulsionLab module they link
// (`EmulsionLab.o` through OTHER_LDFLAGS, no package product dependency: Apps/iOS/AGENTS.md, "Lab build").
#if LAB
    import EmulsionLab
#endif
