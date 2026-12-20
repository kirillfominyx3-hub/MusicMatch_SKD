n = int(input())
mn = 30001
for i in range (n):
    a = int(input())
    if a % 3 == 0 and a < mn:
        mn = a
print (mn)