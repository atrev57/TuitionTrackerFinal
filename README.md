# TuitionTrackerFinal
My final project for CIDM 4390. It is a Tuition Reimbursement Tracker for Pantex.
## Class Diagram
To begin, I coordinated with Claude.AI to build a class diagram. Class diagrams help me see what classes are needed and what information should be added within the class.
Our six core classes are:
Employee: one class with a Role enum covering employee, manager, HR, and payroll, plus a link to the employee's manager.
Claim: One per academic term.
Course: a claim has one or more.
Document: a receipt or grade report. One document can cover several courses, as the description allows.
Payment: The result payroll records.
ClaimHistory: a log of who did what, when, and why.

Also included are the classes:
ReimbursementCalculator: holds the $4,000 per-term limit, the $8,000 per-year limit, and the 60-day submission window. Approves the smallest of three amounts: eligible costs, what's left for the term, and what's left for the year.
ClaimStatus: An enum that tracks a claim from Draft through Manager review, HR review, Approved/Awaiting Payment, and then Paid or Denied, including the two "returned" states.

PlantUML Link: //www.plantuml.com/plantuml/png/ZLTVRvj847_dKwpwSgHjebGwdKvH6vK4d28bsCBaeZnP6nZRgy8ksbrS-Qf-zzjPmB36lhieKjZV_ER_C4k-AasbRghIqqoNGBA6QIOuIO5LRurKK07N99Cq_mwIN9BxaYf5GaOtabR4NqYXXTxNSE5vwZlZDKKuHrAWjMHlZOOu5tp9_WPoFQAKZ0Fg4I7rLdXRLW21gjPxKa7r1b9vtc_aowaV4l6cKgTb7XWPIKK9vAT7IFIqU9o_Hf5vV0gIu25ApTEtT7KN9T4ipfRcj0XUq_dZe_VBixgO7wkMckf6MHDX6imov4L962SFgy5E6cNFQHA5gxlN4ThplXrJB10i5kdyBmC4Bq6S8S_uVueIwo68GtGO9N4K7k89HTvW2x9ztUPa3CndA_CxQ3waGHYjqcWnJxE3Of1Z7mzgo-UxfpZBej26DJwPWEVfiXLqyGwHZY8YfFDeFDtFqz21Pa7yY56VxveT73ZNDpin9AhgKkoXZVYIG7UC2t93bbeolh7ucacb4rg12vVq55f0JQN64hgu52KoSLRicIcis0wnEs50oZjurfHbngfZmPP92Ab66FyOx8CXHoNRiBSIV0qInqZgJdung6ELsdpji7N9vlXiCusvXWr8YwfyQvIcMT6S5b2nF3DkNCd1iHjSAuXuSGpNZQo50Xnvc5P9jM_2pVYzQ0NDMyMqXeazMjTIxA08Aj5OQo7ahA9bruoSAIPu2bG9FdRrWMn0MoUzgd_XA5j2NzxpZ3lWi6Rw5QX4yL1CsvuNfhUCBp5sXN6yC5w87_wuEKXiaxFmJh32OX9q8_bCo9YlXIzXn-07ICFeX_OZaMvMZdfN5fyUbUNVjGhWU_ySOHWZWOkwdoDxS0PfWEz5uGnIZsTCbqS2tLu42ygAeoPMb1TK2xcV0QWJyesanrwOuIarewoSl5vzInt1_vY6BRKsZOS7zEUVVC7wxTdLfkYEa-giMGadLiTuzzuugzZA6zDuMZYlmE1wGVSZpxKzJHstu-0MSQmmCjt3KfHb2ckGmFD9cPTDdeDIwsPQQDL08lH8mrr3tvZ2ddRnRjlJD5vxgnXmk5v6-2ZQZ5LMueotuzNvmhYdPTwKE5NaysS5SiTokBsrmVp47SJoNwRdMPG-hHvZStKDrI9VoE_NrzSkCKYIv-3n1FNF2TLUXSjbF4zMBx6v2bzMOV2w7D8sIdzSzoCPTCij4vgMCo5n_VfGrSuQqEETx8pjQIEugoP6zWOSWZYsadVbWi3PjhwzHFfjFLOoLUVOVCasMqt4-bprFN9Ou2RnfpZn3K88z2zfBfHM7n4RD-DoKD9Rfcm5BCbfn8HcSxmml7iCNft_EYAK5_RxwCgGNr7h2vO0U45bQqLleQsxmTIL1uQF-Px_74cXf3YoQilgSnybVJV8k-khg_VloENbhNtyz8uSH3T4GYsaYLuBubUKKzkksv7o9zJiRTot7Ugk6FNVnFQcKOGgqbatEbPe5TwZngTMmwvoev8BhYdZQagqfeUjY67K63qKv6rlwBsaPvuqlWFfcXuiTqlFq6hAiCjID9ljcJYSlMDKDFwJWPR7k5Dxj_0roBMGLHzxx_kyWeHSoABb-zqcnLQTsqHNLxU7DZGAb3Vq2aNsqz7AyUXy8VLrH85xRpYv6UbuaNu5NZHL-Gy0

Image:
<img width="1133" height="1280" alt="image" src="https://github.com/user-attachments/assets/06781fb8-aa4c-4e17-ba8c-72aff527d69f" />
